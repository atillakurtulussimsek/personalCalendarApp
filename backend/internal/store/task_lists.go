package store

import (
	"context"
	"database/sql"
	"errors"
	"strings"
	"time"

	"github.com/atillasimsek/personal-calendar/backend/internal/db"
	"github.com/atillasimsek/personal-calendar/backend/internal/model"
)

func validateTaskList(l *model.TaskList) error {
	l.Name = strings.TrimSpace(l.Name)
	if l.Name == "" {
		return invalid("list name is required")
	}
	if len(l.Name) > 255 {
		return invalid("list name too long")
	}
	if l.Color == "" {
		l.Color = "#4F5BD5"
	}
	if !colorRe.MatchString(l.Color) {
		return invalid("color must be #RRGGBB")
	}
	return nil
}

func upsertTaskListTx(ctx context.Context, q *db.Queries, userID string, l model.TaskList, existing *db.TaskList, now time.Time) (model.TaskList, error) {
	if err := validateTaskList(&l); err != nil {
		return model.TaskList{}, err
	}
	seq, err := nextSeq(ctx, q)
	if err != nil {
		return model.TaskList{}, err
	}
	updated := l.UpdatedAt
	if updated.IsZero() {
		updated = now
	}
	if existing == nil {
		created := l.CreatedAt
		if created.IsZero() {
			created = now
		}
		err = q.InsertTaskList(ctx, db.InsertTaskListParams{
			ID: l.ID, UserID: userID, Name: l.Name, Color: l.Color,
			CreatedAt: created.UTC(), UpdatedAt: updated.UTC(), DeletedAt: sql.NullTime{}, Version: 1, ServerSeq: seq,
		})
	} else {
		err = q.UpdateTaskList(ctx, db.UpdateTaskListParams{
			Name: l.Name, Color: l.Color, UpdatedAt: updated.UTC(), DeletedAt: sql.NullTime{},
			Version: existing.Version + 1, ServerSeq: seq, ID: l.ID, UserID: userID,
		})
	}
	if err != nil {
		return model.TaskList{}, err
	}
	row, err := q.GetTaskList(ctx, db.GetTaskListParams{ID: l.ID, UserID: userID})
	if err != nil {
		return model.TaskList{}, err
	}
	return model.TaskListFromRow(row), nil
}

// deleteTaskListTx soft-deletes a list and every task in it (subtasks included).
func deleteTaskListTx(ctx context.Context, q *db.Queries, userID string, existing db.TaskList, deletedAt time.Time) (model.TaskList, error) {
	if existing.DeletedAt.Valid {
		return model.TaskListFromRow(existing), nil
	}
	seq, err := nextSeq(ctx, q)
	if err != nil {
		return model.TaskList{}, err
	}
	if err := q.UpdateTaskList(ctx, db.UpdateTaskListParams{
		Name: existing.Name, Color: existing.Color, UpdatedAt: deletedAt.UTC(),
		DeletedAt: sql.NullTime{Time: deletedAt.UTC(), Valid: true}, Version: existing.Version + 1, ServerSeq: seq,
		ID: existing.ID, UserID: userID,
	}); err != nil {
		return model.TaskList{}, err
	}
	tasks, err := q.ListTasksInList(ctx, db.ListTasksInListParams{UserID: userID, ListID: sql.NullString{String: existing.ID, Valid: true}})
	if err != nil {
		return model.TaskList{}, err
	}
	for _, t := range tasks {
		if _, err := deleteTaskRowTx(ctx, q, userID, t, deletedAt); err != nil {
			return model.TaskList{}, err
		}
	}
	row, err := q.GetTaskList(ctx, db.GetTaskListParams{ID: existing.ID, UserID: userID})
	if err != nil {
		return model.TaskList{}, err
	}
	return model.TaskListFromRow(row), nil
}

// CreateTaskList inserts a list via REST.
func (s *Store) CreateTaskList(ctx context.Context, userID string, l model.TaskList) (out model.TaskList, err error) {
	err = s.tx(ctx, func(q *db.Queries) error {
		if _, e := q.GetTaskListForUpdate(ctx, db.GetTaskListForUpdateParams{ID: l.ID, UserID: userID}); e == nil {
			return invalid("list %s already exists", l.ID)
		} else if !errors.Is(e, sql.ErrNoRows) {
			return e
		}
		l.UpdatedAt = time.Time{}
		out, err = upsertTaskListTx(ctx, q, userID, l, nil, s.Now())
		return err
	})
	return out, err
}

// UpdateTaskList replaces a list via REST.
func (s *Store) UpdateTaskList(ctx context.Context, userID string, l model.TaskList) (out model.TaskList, err error) {
	err = s.tx(ctx, func(q *db.Queries) error {
		cur, e := q.GetTaskListForUpdate(ctx, db.GetTaskListForUpdateParams{ID: l.ID, UserID: userID})
		if errors.Is(e, sql.ErrNoRows) || (e == nil && cur.DeletedAt.Valid) {
			return ErrNotFound
		} else if e != nil {
			return e
		}
		if l.Version > 0 && l.Version != cur.Version {
			return &ErrConflict{Current: model.TaskListFromRow(cur)}
		}
		l.UpdatedAt = time.Time{}
		out, err = upsertTaskListTx(ctx, q, userID, l, &cur, s.Now())
		return err
	})
	return out, err
}

// DeleteTaskList soft-deletes a list and its tasks via REST.
func (s *Store) DeleteTaskList(ctx context.Context, userID, id string) error {
	return s.tx(ctx, func(q *db.Queries) error {
		cur, e := q.GetTaskListForUpdate(ctx, db.GetTaskListForUpdateParams{ID: id, UserID: userID})
		if errors.Is(e, sql.ErrNoRows) || (e == nil && cur.DeletedAt.Valid) {
			return ErrNotFound
		} else if e != nil {
			return e
		}
		_, err := deleteTaskListTx(ctx, q, userID, cur, s.Now())
		return err
	})
}

// ListTaskLists returns live lists.
func (s *Store) ListTaskLists(ctx context.Context, userID string) ([]model.TaskList, error) {
	rows, err := s.Queries().ListTaskLists(ctx, userID)
	if err != nil {
		return nil, err
	}
	out := make([]model.TaskList, 0, len(rows))
	for _, r := range rows {
		out = append(out, model.TaskListFromRow(r))
	}
	return out, nil
}

func (s *Store) applyTaskList(ctx context.Context, q *db.Queries, userID string, it PushItem) (PushResult, error) {
	res := PushResult{Entity: it.Entity, ID: it.ID}
	cur, err := q.GetTaskListForUpdate(ctx, db.GetTaskListForUpdateParams{ID: it.ID, UserID: userID})
	exists := err == nil
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return res, err
	}
	apply, _ := decide(exists, cur.Version, cur.UpdatedAt, it)
	if !apply {
		if !exists {
			res.Status = StatusIgnored
			return res, nil
		}
		res.Status = StatusConflict
		res.Version, res.ServerSeq, res.Current = cur.Version, cur.ServerSeq, model.TaskListFromRow(cur)
		return res, nil
	}
	var out model.TaskList
	if it.Op == OpDelete {
		out, err = deleteTaskListTx(ctx, q, userID, cur, it.UpdatedAt)
	} else {
		var l model.TaskList
		if err := decodeData(it.Data, &l); err != nil {
			return res, err
		}
		l.ID, l.UpdatedAt = it.ID, it.UpdatedAt
		var existing *db.TaskList
		if exists {
			existing = &cur
		}
		out, err = upsertTaskListTx(ctx, q, userID, l, existing, s.Now())
	}
	if err != nil {
		return res, err
	}
	res.Status, res.Version, res.ServerSeq = StatusApplied, out.Version, out.ServerSeq
	return res, nil
}
