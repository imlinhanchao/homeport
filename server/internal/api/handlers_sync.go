package api

import (
	"encoding/json"
	"net/http"
	"strings"

	"server-master/internal/store"
)

type SyncGroupItem struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Description string `json:"description"`
	SortOrder   int    `json:"sort_order"`
	CreatedAt   int64  `json:"created_at"`
	UpdatedAt   int64  `json:"updated_at"`
}

type SyncCredentialItem struct {
	ID          string                 `json:"id"`
	Name        string                 `json:"name"`
	AuthType    string                 `json:"auth_type"`
	Username    string                 `json:"username"`
	Description string                 `json:"description"`
	Secret      store.CredentialSecret `json:"secret"`
	CreatedAt   int64                  `json:"created_at"`
	UpdatedAt   int64                  `json:"updated_at"`
}

type SyncServerItem struct {
	ID              string               `json:"id"`
	Name            string               `json:"name"`
	GroupID         string               `json:"group_id"`
	Host            string               `json:"host"`
	Port            int                  `json:"port"`
	CredentialID    string               `json:"credential_id"`
	JumpServerID    string               `json:"jump_server_id"`
	IsLocal         bool                 `json:"is_local"`
	OSType          string               `json:"os_type"`
	Tags            []string             `json:"tags"`
	PollIntervalSec int                  `json:"poll_interval_sec"`
	Status          string               `json:"status,omitempty"`
	OSInfo          string               `json:"os_info,omitempty"`
	KernelInfo      string               `json:"kernel_info,omitempty"`
	CPUModel        string               `json:"cpu_model,omitempty"`
	CPUCores        int                  `json:"cpu_cores,omitempty"`
	Notes           string               `json:"notes"`
	CreatedAt       int64                `json:"created_at"`
	UpdatedAt       int64                `json:"updated_at"`
	LatestMetrics   *store.MetricsSample `json:"latest_metrics,omitempty"`
}

type SyncConflict struct {
	EntityType string `json:"entity_type"`
	ClientID   string `json:"client_id"`
	ServerID   string `json:"server_id"`
	Reason     string `json:"reason"`
}

type SyncRequest struct {
	Groups      []SyncGroupItem      `json:"groups"`
	Credentials []SyncCredentialItem `json:"credentials"`
	Servers     []SyncServerItem     `json:"servers"`
	Tombstones  []store.SyncTombstone `json:"tombstones"`
}

type SyncResponse struct {
	Groups        []SyncGroupItem       `json:"groups"`
	Credentials   []SyncCredentialItem  `json:"credentials"`
	Servers       []SyncServerItem      `json:"servers"`
	Tombstones    []store.SyncTombstone `json:"tombstones"`
	GroupIDRemaps map[string]string     `json:"group_id_remaps"`
	Conflicts     []SyncConflict        `json:"conflicts"`
}

func (a *App) handleSync(w http.ResponseWriter, r *http.Request) {
	var req SyncRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid sync JSON")
		return
	}

	tombList, err := a.St.ListTombstones()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	tombMap := make(map[string]int64, len(tombList))
	for _, t := range tombList {
		tombMap[t.EntityType+":"+t.EntityID] = t.DeletedAt
	}

	groupIDRemaps := make(map[string]string)
	conflicts := make([]SyncConflict, 0)
	poolDirty := false

	// 1. Upsert Groups (check ID LWW, tombstone, or name collision)
	existingGroups, err := a.St.ListServerGroups()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	groupByID := make(map[string]store.ServerGroup, len(existingGroups))
	groupByName := make(map[string]store.ServerGroup, len(existingGroups))
	for _, g := range existingGroups {
		groupByID[g.ID] = g
		groupByName[strings.ToLower(strings.TrimSpace(g.Name))] = g
	}

	for _, ig := range req.Groups {
		if ig.ID == "" || strings.TrimSpace(ig.Name) == "" {
			continue
		}
		if cur, ok := groupByID[ig.ID]; ok {
			if ig.UpdatedAt > cur.UpdatedAt {
				cur.Name = strings.TrimSpace(ig.Name)
				cur.Description = ig.Description
				cur.SortOrder = ig.SortOrder
				cur.UpdatedAt = ig.UpdatedAt
				if err := a.St.UpdateServerGroup(cur); err == nil {
					groupByID[cur.ID] = cur
				}
			}
			continue
		}
		if delAt, deleted := tombMap["group:"+ig.ID]; deleted && delAt >= ig.UpdatedAt {
			continue
		}
		normName := strings.ToLower(strings.TrimSpace(ig.Name))
		if existingByName, collides := groupByName[normName]; collides {
			groupIDRemaps[ig.ID] = existingByName.ID
			continue
		}
		created := ig.CreatedAt
		if created == 0 {
			created = ig.UpdatedAt
		}
		g := store.ServerGroup{
			ID:          ig.ID,
			Name:        strings.TrimSpace(ig.Name),
			Description: ig.Description,
			SortOrder:   ig.SortOrder,
			CreatedAt:   created,
			UpdatedAt:   ig.UpdatedAt,
		}
		if err := a.St.CreateServerGroup(g); err == nil {
			groupByID[g.ID] = g
			groupByName[normName] = g
		}
	}

	// 2. Upsert Credentials (LWW + tombstone)
	existingCreds, err := a.St.ListCredentials()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	credByID := make(map[string]store.Credential, len(existingCreds))
	for _, c := range existingCreds {
		credByID[c.ID] = c
	}

	for _, ic := range req.Credentials {
		if ic.ID == "" || strings.TrimSpace(ic.Name) == "" {
			continue
		}
		authType := ic.AuthType
		if authType != "password" && authType != "private_key" {
			authType = "private_key"
		}
		if cur, ok := credByID[ic.ID]; ok {
			if ic.UpdatedAt > cur.UpdatedAt {
				enc := cur.SecretEnc
				if ic.Secret.Password != "" || ic.Secret.PrivateKey != "" || ic.Secret.Passphrase != "" || ic.Secret.SudoPassword != "" {
					if b, encErr := a.Cipher.EncryptJSON(ic.Secret); encErr == nil {
						enc = b
					}
				}
				cur.Name = strings.TrimSpace(ic.Name)
				cur.AuthType = authType
				cur.Username = strings.TrimSpace(ic.Username)
				cur.Description = ic.Description
				cur.SecretEnc = enc
				cur.UpdatedAt = ic.UpdatedAt
				if err := a.St.UpdateCredential(cur); err == nil {
					credByID[cur.ID] = cur
					poolDirty = true
				}
			}
			continue
		}
		if delAt, deleted := tombMap["credential:"+ic.ID]; deleted && delAt >= ic.UpdatedAt {
			continue
		}
		enc, encErr := a.Cipher.EncryptJSON(ic.Secret)
		if encErr != nil {
			writeErr(w, http.StatusInternalServerError, encErr.Error())
			return
		}
		created := ic.CreatedAt
		if created == 0 {
			created = ic.UpdatedAt
		}
		c := store.Credential{
			ID:          ic.ID,
			Name:        strings.TrimSpace(ic.Name),
			AuthType:    authType,
			Username:    strings.TrimSpace(ic.Username),
			SecretEnc:   enc,
			Description: ic.Description,
			CreatedAt:   created,
			UpdatedAt:   ic.UpdatedAt,
		}
		if err := a.St.CreateCredential(c); err == nil {
			credByID[c.ID] = c
			poolDirty = true
		}
	}

	// 3. Upsert Servers (two-pass for jump_server_id, conflict detection on host:port)
	existingServers, err := a.St.ListServers()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	srvByID := make(map[string]store.Server, len(existingServers))
	for _, s := range existingServers {
		srvByID[s.ID] = s
	}

	type pendingJump struct {
		serverID string
		jumpID   string
	}
	var pendingJumps []pendingJump

	for _, is := range req.Servers {
		if is.ID == "" || is.IsLocal {
			continue
		}
		groupID := is.GroupID
		if mapped, ok := groupIDRemaps[groupID]; ok {
			groupID = mapped
		}
		if groupID != "" {
			if _, ok := groupByID[groupID]; !ok {
				groupID = ""
			}
		}
		credID := is.CredentialID
		if credID != "" {
			if _, ok := credByID[credID]; !ok {
				credID = ""
			}
		}

		if cur, ok := srvByID[is.ID]; ok {
			if is.UpdatedAt > cur.UpdatedAt {
				cur.Name = strings.TrimSpace(is.Name)
				cur.GroupID = groupID
				cur.Host = strings.TrimSpace(is.Host)
				if is.Port > 0 {
					cur.Port = is.Port
				}
				if credID != "" {
					cur.CredentialID = credID
				}
				cur.JumpServerID = is.JumpServerID
				if cur.JumpServerID != "" {
					if _, jOk := srvByID[cur.JumpServerID]; !jOk {
						pendingJumps = append(pendingJumps, pendingJump{serverID: cur.ID, jumpID: cur.JumpServerID})
						cur.JumpServerID = ""
					}
				}
				cur.OSType = store.NormalizeOSType(is.OSType)
				if is.Tags != nil {
					cur.Tags = is.Tags
				}
				if is.PollIntervalSec >= 5 {
					cur.PollIntervalSec = is.PollIntervalSec
				}
				cur.Notes = is.Notes
				cur.UpdatedAt = is.UpdatedAt
				if err := a.St.UpdateServer(cur); err == nil {
					srvByID[cur.ID] = cur
					poolDirty = true
				}
			}
			continue
		}

		if delAt, deleted := tombMap["server:"+is.ID]; deleted && delAt >= is.UpdatedAt {
			continue
		}

		if credID == "" {
			continue
		}

		port := is.Port
		if port <= 0 {
			port = 22
		}
		name := strings.TrimSpace(is.Name)
		normHost := strings.ToLower(strings.TrimSpace(is.Host))
		for _, es := range srvByID {
			if !es.IsLocal && strings.ToLower(strings.TrimSpace(es.Host)) == normHost && es.Port == port {
				if strings.EqualFold(es.Name, name) {
					name += " (本地同步)"
				}
				conflicts = append(conflicts, SyncConflict{
					EntityType: "server",
					ClientID:   is.ID,
					ServerID:   es.ID,
					Reason:     "检测到相同主机地址，已保留双份记录",
				})
				break
			}
		}

		jumpID := is.JumpServerID
		if jumpID != "" {
			if _, jOk := srvByID[jumpID]; !jOk {
				pendingJumps = append(pendingJumps, pendingJump{serverID: is.ID, jumpID: jumpID})
				jumpID = ""
			}
		}

		tags := is.Tags
		if tags == nil {
			tags = []string{}
		}
		poll := is.PollIntervalSec
		if poll < 5 {
			poll = 15
		}
		created := is.CreatedAt
		if created == 0 {
			created = is.UpdatedAt
		}
		srv := store.Server{
			ID:              is.ID,
			Name:            name,
			GroupID:         groupID,
			Host:            strings.TrimSpace(is.Host),
			Port:            port,
			CredentialID:    credID,
			JumpServerID:    jumpID,
			IsLocal:         false,
			OSType:          store.NormalizeOSType(is.OSType),
			Tags:            tags,
			PollIntervalSec: poll,
			Status:          "unknown",
			Notes:           is.Notes,
			CreatedAt:       created,
			UpdatedAt:       is.UpdatedAt,
		}
		if err := a.St.CreateServer(srv); err == nil {
			srvByID[srv.ID] = srv
			poolDirty = true
		}
	}

	for _, pj := range pendingJumps {
		if _, jOk := srvByID[pj.jumpID]; !jOk {
			continue
		}
		if srv, sOk := srvByID[pj.serverID]; sOk {
			srv.JumpServerID = pj.jumpID
			if err := a.St.UpdateServer(srv); err == nil {
				srvByID[srv.ID] = srv
			}
		}
	}

	// 4. Apply Client Tombstones in FK-safe order: server -> credential -> group
	var serverTombs, credTombs, groupTombs []store.SyncTombstone
	for _, t := range req.Tombstones {
		switch t.EntityType {
		case "server":
			serverTombs = append(serverTombs, t)
		case "credential":
			credTombs = append(credTombs, t)
		case "group":
			groupTombs = append(groupTombs, t)
		}
	}

	for _, t := range serverTombs {
		cur, exists := srvByID[t.EntityID]
		if exists && t.DeletedAt > cur.UpdatedAt && !cur.IsLocal {
			if err := a.St.DeleteServer(t.EntityID); err == nil {
				delete(srvByID, t.EntityID)
				_ = a.St.UpsertTombstone("server", t.EntityID, t.DeletedAt)
				poolDirty = true
			}
		} else if !exists {
			_ = a.St.UpsertTombstone("server", t.EntityID, t.DeletedAt)
		}
	}

	for _, t := range credTombs {
		cur, exists := credByID[t.EntityID]
		if exists && t.DeletedAt > cur.UpdatedAt {
			referenced := false
			for _, s := range srvByID {
				if s.CredentialID == t.EntityID {
					referenced = true
					break
				}
			}
			if !referenced {
				if err := a.St.DeleteCredential(t.EntityID); err == nil {
					delete(credByID, t.EntityID)
					_ = a.St.UpsertTombstone("credential", t.EntityID, t.DeletedAt)
					poolDirty = true
				}
			}
		} else if !exists {
			_ = a.St.UpsertTombstone("credential", t.EntityID, t.DeletedAt)
		}
	}

	for _, t := range groupTombs {
		cur, exists := groupByID[t.EntityID]
		if exists && t.DeletedAt > cur.UpdatedAt {
			if err := a.St.DeleteServerGroup(t.EntityID); err == nil {
				delete(groupByID, t.EntityID)
				_ = a.St.UpsertTombstone("group", t.EntityID, t.DeletedAt)
			}
		} else if !exists {
			_ = a.St.UpsertTombstone("group", t.EntityID, t.DeletedAt)
		}
	}

	if poolDirty {
		a.Pool.Close()
	}

	// 5. Build merged response
	finalGroups, err := a.St.ListServerGroups()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	finalCreds, err := a.St.ListCredentials()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	finalServers, err := a.St.ListServers()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	finalTombs, err := a.St.ListTombstones()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}

	respGroups := make([]SyncGroupItem, 0, len(finalGroups))
	for _, g := range finalGroups {
		respGroups = append(respGroups, SyncGroupItem{
			ID:          g.ID,
			Name:        g.Name,
			Description: g.Description,
			SortOrder:   g.SortOrder,
			CreatedAt:   g.CreatedAt,
			UpdatedAt:   g.UpdatedAt,
		})
	}

	respCreds := make([]SyncCredentialItem, 0, len(finalCreds))
	for _, c := range finalCreds {
		var sec store.CredentialSecret
		_ = a.Cipher.DecryptJSON(c.SecretEnc, &sec)
		respCreds = append(respCreds, SyncCredentialItem{
			ID:          c.ID,
			Name:        c.Name,
			AuthType:    c.AuthType,
			Username:    c.Username,
			Description: c.Description,
			Secret:      sec,
			CreatedAt:   c.CreatedAt,
			UpdatedAt:   c.UpdatedAt,
		})
	}

	respServers := make([]SyncServerItem, 0, len(finalServers))
	for _, s := range finalServers {
		m, _ := a.St.GetLatestMetrics(s.ID)
		respServers = append(respServers, SyncServerItem{
			ID:              s.ID,
			Name:            s.Name,
			GroupID:         s.GroupID,
			Host:            s.Host,
			Port:            s.Port,
			CredentialID:    s.CredentialID,
			JumpServerID:    s.JumpServerID,
			IsLocal:         s.IsLocal,
			OSType:          s.OSType,
			Tags:            s.Tags,
			PollIntervalSec: s.PollIntervalSec,
			Status:          s.Status,
			OSInfo:          s.OSInfo,
			KernelInfo:      s.KernelInfo,
			CPUModel:        s.CPUModel,
			CPUCores:        s.CPUCores,
			Notes:           s.Notes,
			CreatedAt:       s.CreatedAt,
			UpdatedAt:       s.UpdatedAt,
			LatestMetrics:   m,
		})
	}

	writeJSON(w, http.StatusOK, SyncResponse{
		Groups:        respGroups,
		Credentials:   respCreds,
		Servers:       respServers,
		Tombstones:    finalTombs,
		GroupIDRemaps: groupIDRemaps,
		Conflicts:     conflicts,
	})
}
