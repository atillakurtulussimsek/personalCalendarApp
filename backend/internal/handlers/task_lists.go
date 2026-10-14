package handlers

import (
	"net/http"

	"github.com/atillasimsek/personal-calendar/backend/internal/httpx"
	"github.com/atillasimsek/personal-calendar/backend/internal/model"
)

func (h *Handlers) listTaskLists(w http.ResponseWriter, r *http.Request) {
	out, err := h.Store.ListTaskLists(r.Context(), httpx.UserID(r.Context()))
	if err != nil {
		httpx.WriteError(w, err)
		return
	}
	httpx.WriteJSON(w, http.StatusOK, map[string]any{"task_lists": out})
}

func (h *Handlers) createTaskList(w http.ResponseWriter, r *http.Request) {
	var in model.TaskList
	if err := httpx.DecodeJSON(r, &in); err != nil {
		httpx.WriteError(w, err)
		return
	}
	id, err := ensureID(in.ID)
	if err != nil {
		httpx.WriteError(w, err)
		return
	}
	in.ID = id
	out, err := h.Store.CreateTaskList(r.Context(), httpx.UserID(r.Context()), in)
	if err != nil {
		httpx.WriteError(w, mapErr(err))
		return
	}
	h.changed(r, out.ServerSeq)
	httpx.WriteJSON(w, http.StatusCreated, out)
}

func (h *Handlers) updateTaskList(w http.ResponseWriter, r *http.Request) {
	id, err := idParam(r)
	if err != nil {
		httpx.WriteError(w, err)
		return
	}
	var in model.TaskList
	if err := httpx.DecodeJSON(r, &in); err != nil {
		httpx.WriteError(w, err)
		return
	}
	in.ID = id
	out, err := h.Store.UpdateTaskList(r.Context(), httpx.UserID(r.Context()), in)
	if err != nil {
		httpx.WriteError(w, mapErr(err))
		return
	}
	h.changed(r, out.ServerSeq)
	httpx.WriteJSON(w, http.StatusOK, out)
}

func (h *Handlers) deleteTaskList(w http.ResponseWriter, r *http.Request) {
	id, err := idParam(r)
	if err != nil {
		httpx.WriteError(w, err)
		return
	}
	if err := h.Store.DeleteTaskList(r.Context(), httpx.UserID(r.Context()), id); err != nil {
		httpx.WriteError(w, mapErr(err))
		return
	}
	h.changed(r, 0)
	httpx.WriteJSON(w, http.StatusNoContent, nil)
}
