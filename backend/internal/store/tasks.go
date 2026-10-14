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

func validateTask(t *model.Task) error {
	t.Title = strings.TrimSpace(t.Title)
	if t.Title == "" {
		return invalid("task title is required")
	}
	if len(t.Title) > 512 {
		return invalid("task title too long")
	}
	return nil
}

// resolveHierarchy validates parent/list links of t (owned by userID).
//
//   - a missing or deleted parent is dropped (offline subtask of a task deleted elsewhere)
//   - a task cannot be its own ancestor (cycle check, any depth)
//   - a subtask always lives in its parent's list
//   - a missing or deleted list is dropped
func resolveHierarchy(ctx context.Context, q *db.Queries, userID string, t *model.Task) error {
	if t.ParentID != nil {
		if *t.ParentID == t.ID {
			return invalid("a task cannot be its own parent")
		}
		parent, err := q.GetTask(ctx, db.GetTaskParams{ID: *t.ParentID, UserID: userID})
		switch {
		case errors.Is(err, sql.ErrNoRows) || (err == nil && parent.DeletedAt.Valid):
			t.ParentID = nil
		case err != nil:
			return err
		default:
			// walk up: reaching t.ID means the new parent is one of t's descendants
			cur := parent
			for depth := 0; cur.ParentID.Valid; depth++ {
				if cur.ParentID.String == t.ID || depth > 200 {
					return invalid("a task cannot be moved under its own subtask")
				}
				next, err := q.GetTask(ctx, db.GetTaskParams{ID: cur.ParentID.String, UserID: userID})
				if errors.Is(err, sql.ErrNoRows) {
					break
				} else if err != nil {
					return err
				}
				cur = next
			}
			if parent.ListID.Valid {
				l := parent.ListID.String
				t.ListID = &l
			} else {
				t.ListID = nil
			}
		}
	}
	if t.ListID != nil && t.ParentID == nil {
		list, err := q.GetTaskList(ctx, db.GetTaskListParams{ID: *t.ListID, UserID: userID})
		if errors.Is(err, sql.ErrNoRows) || (err == nil && list.DeletedAt.Valid) {
			t.ListID = nil
		} else if err != nil {
			return err
		}
	}
	return nil
}

func upsertTaskTx(ctx context.Context, q *db.Queries, userID string, t model.Task, existing *db.Task, now time.Time) (model.Task, error) {
	if err := validateTask(&t); err != nil {
		return model.Task{}, err
	}
	if t.NoteID != nil {
		n, err := q.GetNote(ctx, db.GetNoteParams{ID: *t.NoteID, UserID: userID})
		if errors.Is(err, sql.ErrNoRows) || (err == nil && n.DeletedAt.Valid) {
			t.NoteID = nil
		} else if err != nil {
			return model.Task{}, err
		}
	}
	if err := resolveHierarchy(ctx, q, userID, &t); err != nil {
		return model.Task{}, err
	}
	seq, err := nextSeq(ctx, q)
	if err != nil {
		return model.Task{}, err
	}
	updated := t.UpdatedAt
	if updated.IsZero() {
		updated = now
	}
	if existing == nil {
		created := t.CreatedAt
		if created.IsZero() {
			created = now
		}
		err = q.InsertTask(ctx, db.InsertTaskParams{
			ID: t.ID, UserID: userID, Title: t.Title, DueAt: model.ToNullTime(t.DueAt), Done: t.Done, NoteID: model.ToNullString(t.NoteID),
			ParentID: model.ToNullString(t.ParentID), ListID: model.ToNullString(t.ListID),
			CreatedAt: created.UTC(), UpdatedAt: updated.UTC(), DeletedAt: sql.NullTime{}, Version: 1, ServerSeq: seq,
		})
	} else {
		err = q.UpdateTask(ctx, db.UpdateTaskParams{
			Title: t.Title, DueAt: model.ToNullTime(t.DueAt), Done: t.Done, NoteID: model.ToNullString(t.NoteID),
			ParentID: model.ToNullString(t.ParentID), ListID: model.ToNullString(t.ListID),
			UpdatedAt: updated.UTC(), DeletedAt: sql.NullTime{}, Version: existing.Version + 1, ServerSeq: seq, ID: t.ID, UserID: userID,
		})
	}
	if err != nil {
		return model.Task{}, err
	}
	// subtasks follow their parent into another list
	if existing != nil && existing.ListID != model.ToNullString(t.ListID) {
		if err := moveSubtreeToList(ctx, q, userID, t.ID, model.ToNullString(t.ListID), updated, 0); err != nil {
			return model.Task{}, err
		}
	}
	row, err := q.GetTask(ctx, db.GetTaskParams{ID: t.ID, UserID: userID})
	if err != nil {
		return model.Task{}, err
	}
	return model.TaskFromRow(row), nil
}

func moveSubtreeToList(ctx context.Context, q *db.Queries, userID, parentID string, list sql.NullString, at time.Time, depth int) error {
	if depth > 200 {
		return nil
	}
	children, err := q.ListTaskChildren(ctx, db.ListTaskChildrenParams{UserID: userID, ParentID: sql.NullString{String: parentID, Valid: true}})
	if err != nil {
		return err
	}
	for _, c := range children {
		if c.ListID != list {
			seq, err := nextSeq(ctx, q)
			if err != nil {
				return err
			}
			if err := q.UpdateTask(ctx, db.UpdateTaskParams{
				Title: c.Title, DueAt: c.DueAt, Done: c.Done, NoteID: c.NoteID, ParentID: c.ParentID, ListID: list,
				UpdatedAt: at.UTC(), DeletedAt: c.DeletedAt, Version: c.Version + 1, ServerSeq: seq, ID: c.ID, UserID: userID,
			}); err != nil {
				return err
			}
		}
		if err := moveSubtreeToList(ctx, q, userID, c.ID, list, at, depth+1); err != nil {
			return err
		}
	}
	return nil
}

func deleteTaskRowTx(ctx context.Context, q *db.Queries, userID string, existing db.Task, deletedAt time.Time) (model.Task, error) {
	if existing.DeletedAt.Valid {
		return model.TaskFromRow(existing), nil
	}
	seq, err := nextSeq(ctx, q)
	if err != nil {
		return model.Task{}, err
	}
	err = q.UpdateTask(ctx, db.UpdateTaskParams{
		Title: existing.Title, DueAt: existing.DueAt, Done: existing.Done, NoteID: existing.NoteID,
		ParentID: existing.ParentID, ListID: existing.ListID,
		UpdatedAt: deletedAt.UTC(), DeletedAt: sql.NullTime{Time: deletedAt.UTC(), Valid: true},
		Version: existing.Version + 1, ServerSeq: seq, ID: existing.ID, UserID: userID,
	})
	if err != nil {
		return model.Task{}, err
	}
	row, err := q.GetTask(ctx, db.GetTaskParams{ID: existing.ID, UserID: userID})
	if err != nil {
		return model.Task{}, err
	}
	return model.TaskFromRow(row), nil
}

// deleteTaskTx soft-deletes a task and its whole subtree.
func deleteTaskTx(ctx context.Context, q *db.Queries, userID string, existing db.Task, deletedAt time.Time) (model.Task, error) {
	out, err := deleteTaskRowTx(ctx, q, userID, existing, deletedAt)
	if err != nil {
		return out, err
	}
	return out, deleteSubtree(ctx, q, userID, existing.ID, deletedAt, 0)
}

func deleteSubtree(ctx context.Context, q *db.Queries, userID, parentID string, at time.Time, depth int) error {
	if depth > 200 {
		return nil
	}
	children, err := q.ListTaskChildren(ctx, db.ListTaskChildrenParams{UserID: userID, ParentID: sql.NullString{String: parentID, Valid: true}})
	if err != nil {
		return err
	}
	for _, c := range children {
		if _, err := deleteTaskRowTx(ctx, q, userID, c, at); err != nil {
			return err
		}
		if err := deleteSubtree(ctx, q, userID, c.ID, at, depth+1); err != nil {
			return err
		}
	}
	return nil
}

// CreateTask inserts a task via REST.
func (s *Store) CreateTask(ctx context.Context, userID string, t model.Task) (out model.Task, err error) {
	err = s.tx(ctx, func(q *db.Queries) error {
		if _, e := q.GetTaskForUpdate(ctx, db.GetTaskForUpdateParams{ID: t.ID, UserID: userID}); e == nil {
			return invalid("task %s already exists", t.ID)
		} else if !errors.Is(e, sql.ErrNoRows) {
			return e
		}
		t.UpdatedAt = time.Time{}
		out, err = upsertTaskTx(ctx, q, userID, t, nil, s.Now())
		return err
	})
	return out, err
}

// UpdateTask replaces a task via REST.
func (s *Store) UpdateTask(ctx context.Context, userID string, t model.Task) (out model.Task, err error) {
	err = s.tx(ctx, func(q *db.Queries) error {
		cur, e := q.GetTaskForUpdate(ctx, db.GetTaskForUpdateParams{ID: t.ID, UserID: userID})
		if errors.Is(e, sql.ErrNoRows) || (e == nil && cur.DeletedAt.Valid) {
			return ErrNotFound
		} else if e != nil {
			return e
		}
		if t.Version > 0 && t.Version != cur.Version {
			return &ErrConflict{Current: model.TaskFromRow(cur)}
		}
		t.UpdatedAt = time.Time{}
		out, err = upsertTaskTx(ctx, q, userID, t, &cur, s.Now())
		return err
	})
	return out, err
}

// DeleteTask soft-deletes a task via REST.
func (s *Store) DeleteTask(ctx context.Context, userID, id string) error {
	return s.tx(ctx, func(q *db.Queries) error {
		cur, e := q.GetTaskForUpdate(ctx, db.GetTaskForUpdateParams{ID: id, UserID: userID})
		if errors.Is(e, sql.ErrNoRows) || (e == nil && cur.DeletedAt.Valid) {
			return ErrNotFound
		} else if e != nil {
			return e
		}
		_, err := deleteTaskTx(ctx, q, userID, cur, s.Now())
		return err
	})
}

// GetTask fetches a live task.
func (s *Store) GetTask(ctx context.Context, userID, id string) (model.Task, error) {
	row, err := s.Queries().GetTask(ctx, db.GetTaskParams{ID: id, UserID: userID})
	if errors.Is(err, sql.ErrNoRows) || (err == nil && row.DeletedAt.Valid) {
		return model.Task{}, ErrNotFound
	}
	if err != nil {
		return model.Task{}, err
	}
	return model.TaskFromRow(row), nil
}

// ListTasks lists live tasks (open first, then by due date).
func (s *Store) ListTasks(ctx context.Context, userID string, limit, offset int32) ([]model.Task, error) {
	if limit <= 0 || limit > 500 {
		limit = 200
	}
	rows, err := s.Queries().ListTasks(ctx, db.ListTasksParams{UserID: userID, Limit: limit, Offset: offset})
	if err != nil {
		return nil, err
	}
	out := make([]model.Task, 0, len(rows))
	for _, r := range rows {
		out = append(out, model.TaskFromRow(r))
	}
	return out, nil
}

func (s *Store) applyTask(ctx context.Context, q *db.Queries, userID string, it PushItem) (PushResult, error) {
	res := PushResult{Entity: it.Entity, ID: it.ID}
	cur, err := q.GetTaskForUpdate(ctx, db.GetTaskForUpdateParams{ID: it.ID, UserID: userID})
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
		res.Version, res.ServerSeq, res.Current = cur.Version, cur.ServerSeq, model.TaskFromRow(cur)
		return res, nil
	}
	var out model.Task
	if it.Op == OpDelete {
		out, err = deleteTaskTx(ctx, q, userID, cur, it.UpdatedAt)
	} else {
		var t model.Task
		if err := decodeData(it.Data, &t); err != nil {
			return res, err
		}
		t.ID, t.UpdatedAt = it.ID, it.UpdatedAt
		var existing *db.Task
		if exists {
			existing = &cur
		}
		out, err = upsertTaskTx(ctx, q, userID, t, existing, s.Now())
	}
	if err != nil {
		return res, err
	}
	res.Status, res.Version, res.ServerSeq = StatusApplied, out.Version, out.ServerSeq
	return res, nil
}
