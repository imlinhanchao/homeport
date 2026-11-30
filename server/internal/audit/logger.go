package audit

import (
	"time"

	"github.com/google/uuid"
	"server-master/internal/store"
)

// Logger writes structured operational audit events to SQLite.
type Logger struct {
	st *store.Store
}

// NewLogger creates an audit Logger.
func NewLogger(st *store.Store) *Logger {
	return &Logger{st: st}
}

// Record persists an audit log entry.
func (l *Logger) Record(source, actor, serverID, serverName, action, command, status, detail string, durationMs int64) {
	if l == nil || l.st == nil {
		return
	}
	_ = l.st.InsertAuditLog(store.AuditLog{
		ID:         uuid.NewString(),
		TS:         time.Now().Unix(),
		Source:     source,
		ActorName:  actor,
		ServerID:   serverID,
		ServerName: serverName,
		Action:     action,
		Command:    command,
		Status:     status,
		Detail:     detail,
		DurationMs: durationMs,
	})
}
