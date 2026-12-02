package store

// ListTombstones returns all recorded sync deletion tombstones.
func (s *Store) ListTombstones() ([]SyncTombstone, error) {
	rows, err := s.DB.Query(`SELECT entity_type, entity_id, deleted_at FROM sync_tombstones ORDER BY deleted_at DESC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]SyncTombstone, 0)
	for rows.Next() {
		var t SyncTombstone
		if err := rows.Scan(&t.EntityType, &t.EntityID, &t.DeletedAt); err != nil {
			return nil, err
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

// UpsertTombstone inserts or updates a deletion tombstone keeping the latest deleted_at.
func (s *Store) UpsertTombstone(entityType, entityID string, deletedAt int64) error {
	_, err := s.DB.Exec(
		`INSERT INTO sync_tombstones(entity_type, entity_id, deleted_at) VALUES(?,?,?)
		 ON CONFLICT(entity_type, entity_id) DO UPDATE SET deleted_at = CASE WHEN excluded.deleted_at > sync_tombstones.deleted_at THEN excluded.deleted_at ELSE sync_tombstones.deleted_at END`,
		entityType, entityID, deletedAt,
	)
	return err
}

// DeleteTombstone removes a tombstone when an entity is recreated.
func (s *Store) DeleteTombstone(entityType, entityID string) error {
	_, err := s.DB.Exec(`DELETE FROM sync_tombstones WHERE entity_type=? AND entity_id=?`, entityType, entityID)
	return err
}
