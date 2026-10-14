-- Task lists ("Yeni Nesil Eğitim Kurumları") and nested tasks (unlimited depth).
CREATE TABLE task_lists (
  id         CHAR(36)     NOT NULL PRIMARY KEY,
  user_id    CHAR(36)     NOT NULL,
  name       VARCHAR(255) NOT NULL,
  color      VARCHAR(16)  NOT NULL DEFAULT '#4F5BD5',
  created_at DATETIME(6)  NOT NULL,
  updated_at DATETIME(6)  NOT NULL,
  deleted_at DATETIME(6)  NULL,
  version    BIGINT       NOT NULL DEFAULT 1,
  server_seq BIGINT       NOT NULL,
  KEY idx_task_lists_user_seq (user_id, server_seq),
  CONSTRAINT fk_task_lists_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

ALTER TABLE tasks
  ADD COLUMN parent_id CHAR(36) NULL,
  ADD COLUMN list_id   CHAR(36) NULL,
  ADD KEY idx_tasks_parent (user_id, parent_id),
  ADD KEY idx_tasks_list (user_id, list_id);
