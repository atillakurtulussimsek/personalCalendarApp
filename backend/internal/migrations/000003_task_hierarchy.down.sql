ALTER TABLE tasks DROP KEY idx_tasks_list, DROP KEY idx_tasks_parent, DROP COLUMN list_id, DROP COLUMN parent_id;
DROP TABLE IF EXISTS task_lists;
