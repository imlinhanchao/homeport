package store

import (
	"database/sql"
	"errors"
)

// ListServerCommands returns the saved operational commands for one server, oldest first.
func (s *Store) ListServerCommands(serverID string) ([]ServerCommand, error) {
	rows, err := s.DB.Query(
		`SELECT id, server_id, name, content, description, use_sudo, created_at, updated_at
		 FROM server_commands WHERE server_id=? ORDER BY created_at ASC, name ASC`,
		serverID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]ServerCommand, 0)
	for rows.Next() {
		var cmd ServerCommand
		var useSudo int
		if err := rows.Scan(&cmd.ID, &cmd.ServerID, &cmd.Name, &cmd.Content, &cmd.Description, &useSudo, &cmd.CreatedAt, &cmd.UpdatedAt); err != nil {
			return nil, err
		}
		cmd.UseSudo = useSudo != 0
		out = append(out, cmd)
	}
	return out, rows.Err()
}

// GetServerCommand returns a command by server and command ID.
func (s *Store) GetServerCommand(serverID, id string) (*ServerCommand, error) {
	var cmd ServerCommand
	var useSudo int
	err := s.DB.QueryRow(
		`SELECT id, server_id, name, content, description, use_sudo, created_at, updated_at
		 FROM server_commands WHERE id=? AND server_id=?`,
		id, serverID,
	).Scan(&cmd.ID, &cmd.ServerID, &cmd.Name, &cmd.Content, &cmd.Description, &useSudo, &cmd.CreatedAt, &cmd.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	cmd.UseSudo = useSudo != 0
	return &cmd, nil
}

// CreateServerCommand inserts a server-scoped operational command.
func (s *Store) CreateServerCommand(cmd ServerCommand) error {
	_, err := s.DB.Exec(
		`INSERT INTO server_commands(id, server_id, name, content, description, use_sudo, created_at, updated_at)
		 VALUES(?,?,?,?,?,?,?,?)`,
		cmd.ID, cmd.ServerID, cmd.Name, cmd.Content, cmd.Description, boolToInt(cmd.UseSudo), cmd.CreatedAt, cmd.UpdatedAt,
	)
	return err
}

// UpdateServerCommand updates an existing server-scoped command.
func (s *Store) UpdateServerCommand(cmd ServerCommand) error {
	_, err := s.DB.Exec(
		`UPDATE server_commands SET name=?, content=?, description=?, use_sudo=?, updated_at=? WHERE id=? AND server_id=?`,
		cmd.Name, cmd.Content, cmd.Description, boolToInt(cmd.UseSudo), cmd.UpdatedAt, cmd.ID, cmd.ServerID,
	)
	return err
}

// DeleteServerCommand removes one server-scoped command.
func (s *Store) DeleteServerCommand(serverID, id string) error {
	_, err := s.DB.Exec(`DELETE FROM server_commands WHERE id=? AND server_id=?`, id, serverID)
	return err
}
