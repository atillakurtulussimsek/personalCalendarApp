-- name: InsertTaskList :exec
INSERT INTO task_lists (id, user_id, name, color, created_at, updated_at, deleted_at, version, server_seq)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);

-- name: UpdateTaskList :exec
UPDATE task_lists SET name = ?, color = ?, updated_at = ?, deleted_at = ?, version = ?, server_seq = ?
WHERE id = ? AND user_id = ?;

-- name: GetTaskList :one
SELECT * FROM task_lists WHERE id = ? AND user_id = ? LIMIT 1;

-- name: GetTaskListForUpdate :one
SELECT * FROM task_lists WHERE id = ? AND user_id = ? LIMIT 1 FOR UPDATE;

-- name: ListTaskLists :many
SELECT * FROM task_lists WHERE user_id = ? AND deleted_at IS NULL ORDER BY name;

-- name: PullTaskLists :many
SELECT * FROM task_lists WHERE user_id = ? AND server_seq > ? ORDER BY server_seq LIMIT ?;
