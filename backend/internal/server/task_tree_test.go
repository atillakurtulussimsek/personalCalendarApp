package server_test

import (
	"testing"
	"time"

	"github.com/google/uuid"

	"github.com/atillasimsek/personal-calendar/backend/internal/model"
	"github.com/atillasimsek/personal-calendar/backend/internal/store"
)

func TestTaskHierarchyAndLists(t *testing.T) {
	e := newEnv(t)
	e.register("tree@example.com")

	list := decode[model.TaskList](t, e.must("POST", "/task-lists", map[string]any{"name": "Yeni Nesil Eğitim Kurumları", "color": "#3B82F6"}, 201).Raw)
	if r := e.do("POST", "/task-lists", map[string]any{"name": " "}); r.Status != 422 {
		t.Fatalf("want 422 for empty list name, got %d", r.Status)
	}
	root := decode[model.Task](t, e.must("POST", "/tasks", map[string]any{"title": "12.Sınıf Veli Toplantısı", "list_id": list.ID}, 201).Raw)
	// child without list_id inherits the parent's list
	child := decode[model.Task](t, e.must("POST", "/tasks", map[string]any{"title": "Analiz baskıları", "parent_id": root.ID}, 201).Raw)
	if child.ListID == nil || *child.ListID != list.ID || *child.ParentID != root.ID {
		t.Fatalf("child did not inherit list: %+v", child)
	}
	grand := decode[model.Task](t, e.must("POST", "/tasks", map[string]any{"title": "Ciltleme", "parent_id": child.ID}, 201).Raw)

	// cycles and self-parenting are rejected
	if r := e.do("PUT", "/tasks/"+root.ID, map[string]any{"title": "x", "parent_id": grand.ID}); r.Status != 422 {
		t.Fatalf("cycle accepted: %d %s", r.Status, r.Raw)
	}
	if r := e.do("PUT", "/tasks/"+root.ID, map[string]any{"title": "x", "parent_id": root.ID}); r.Status != 422 {
		t.Fatalf("self parent accepted: %d", r.Status)
	}
	// unknown parent is dropped (task becomes a root)
	orphan := decode[model.Task](t, e.must("POST", "/tasks", map[string]any{"title": "o", "parent_id": uuid.NewString()}, 201).Raw)
	if orphan.ParentID != nil {
		t.Fatal("dangling parent kept")
	}

	// moving the root to another list moves the whole subtree
	other := decode[model.TaskList](t, e.must("POST", "/task-lists", map[string]any{"name": "Ev"}, 201).Raw)
	e.must("PUT", "/tasks/"+root.ID, map[string]any{"title": "12.Sınıf Veli Toplantısı", "list_id": other.ID}, 200)
	g := decode[model.Task](t, e.must("GET", "/tasks/"+grand.ID, nil, 200).Raw)
	if g.ListID == nil || *g.ListID != other.ID {
		t.Fatalf("grandchild did not follow: %+v", g)
	}

	// deleting a task deletes its subtree
	e.must("DELETE", "/tasks/"+child.ID, nil, 204)
	if r := e.do("GET", "/tasks/"+grand.ID, nil); r.Status != 404 {
		t.Fatal("grandchild survived parent delete")
	}
	e.must("GET", "/tasks/"+root.ID, nil, 200)

	// deleting a list deletes its tasks; pull returns lists and tombstones
	e.must("DELETE", "/task-lists/"+other.ID, nil, 204)
	if r := e.do("GET", "/tasks/"+root.ID, nil); r.Status != 404 {
		t.Fatal("task survived list delete")
	}
	p := e.pull(0)
	if len(p.TaskLists) != 2 {
		t.Fatalf("pull task lists: %d", len(p.TaskLists))
	}

	// sync push of a list and a nested task
	lid, pid, cid := uuid.NewString(), uuid.NewString(), uuid.NewString()
	now := time.Now().UTC()
	res := e.push(
		item("task_list", "upsert", lid, 0, now, model.TaskList{Name: "Okul"}),
		item("task", "upsert", pid, 0, now, model.Task{Title: "Ana", ListID: &lid}),
		item("task", "upsert", cid, 0, now, model.Task{Title: "Alt", ParentID: &pid}),
	)
	for _, r := range res.Results {
		if r.Status != store.StatusApplied {
			t.Fatalf("push: %+v", r)
		}
	}
	c := decode[model.Task](t, e.must("GET", "/tasks/"+cid, nil, 200).Raw)
	if c.ListID == nil || *c.ListID != lid {
		t.Fatalf("pushed child list: %+v", c)
	}
}
