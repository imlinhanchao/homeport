package api

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"regexp"
	"strings"
	"sync"
	"time"
)

const (
	defaultGitHubReleaseRepo = "imlinhanchao/svr"
	settingKeyGitHubRepo     = "github_release_repo"
	releaseCacheTTL          = 60 * time.Second
)

var (
	githubRepoPattern = regexp.MustCompile(`^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$`)

	releaseCacheMu sync.Mutex
	releaseCache   = map[string]cachedRelease{}
)

type cachedRelease struct {
	fetchedAt time.Time
	status    int
	body      []byte
}

func githubAPIBaseURL() string {
	if base := strings.TrimSpace(os.Getenv("SERVER_MASTER_GITHUB_API_URL")); base != "" {
		return strings.TrimRight(base, "/")
	}
	return "https://api.github.com"
}

func normalizeGitHubRepo(raw string) string {
	repo := strings.TrimSpace(raw)
	repo = strings.TrimPrefix(repo, "https://github.com/")
	repo = strings.TrimPrefix(repo, "http://github.com/")
	repo = strings.TrimSuffix(repo, ".git")
	repo = strings.Trim(repo, "/")
	return repo
}

func (a *App) getGitHubReleaseRepo() string {
	repo, err := a.St.GetSetting(settingKeyGitHubRepo)
	if err != nil {
		return defaultGitHubReleaseRepo
	}
	repo = normalizeGitHubRepo(repo)
	if !githubRepoPattern.MatchString(repo) {
		return defaultGitHubReleaseRepo
	}
	return repo
}

// handleGetReleaseConfig returns the configured GitHub repository for client/server release downloads.
func (a *App) handleGetReleaseConfig(w http.ResponseWriter, r *http.Request) {
	repo := a.getGitHubReleaseRepo()
	writeJSON(w, http.StatusOK, map[string]string{
		"github_repo": repo,
		"release_url": fmt.Sprintf("https://github.com/%s/releases", repo),
	})
}

// handleUpdateReleaseConfig allows an admin to customize the GitHub repository used for release downloads.
func (a *App) handleUpdateReleaseConfig(w http.ResponseWriter, r *http.Request) {
	var req struct {
		GitHubRepo string `json:"github_repo"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid json")
		return
	}
	repo := normalizeGitHubRepo(req.GitHubRepo)
	if repo == "" {
		repo = defaultGitHubReleaseRepo
	}
	if !githubRepoPattern.MatchString(repo) {
		writeErr(w, http.StatusBadRequest, "invalid github_repo format, expected owner/repo")
		return
	}
	if err := a.St.SetSetting(settingKeyGitHubRepo, repo); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	releaseCacheMu.Lock()
	delete(releaseCache, repo)
	releaseCacheMu.Unlock()

	writeJSON(w, http.StatusOK, map[string]string{
		"github_repo": repo,
		"release_url": fmt.Sprintf("https://github.com/%s/releases", repo),
	})
}

// handleGetLatestRelease proxies the GitHub Releases API latest endpoint with short-lived caching.
func (a *App) handleGetLatestRelease(w http.ResponseWriter, r *http.Request) {
	repo := a.getGitHubReleaseRepo()
	forceRefresh := r.URL.Query().Get("refresh") == "1"
	cacheKey := githubAPIBaseURL() + "|" + repo

	if !forceRefresh {
		releaseCacheMu.Lock()
		if entry, ok := releaseCache[cacheKey]; ok && time.Since(entry.fetchedAt) < releaseCacheTTL {
			releaseCacheMu.Unlock()
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(entry.status)
			_, _ = w.Write(entry.body)
			return
		}
		releaseCacheMu.Unlock()
	}

	endpoint := fmt.Sprintf("%s/repos/%s/releases/latest", githubAPIBaseURL(), repo)
	req, err := http.NewRequestWithContext(r.Context(), http.MethodGet, endpoint, nil)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	req.Header.Set("Accept", "application/vnd.github+json")
	req.Header.Set("User-Agent", "server-master-release-client")

	client := &http.Client{Timeout: 12 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		writeErr(w, http.StatusBadGateway, "failed to reach GitHub API: "+err.Error())
		return
	}
	defer resp.Body.Close()

	body, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		writeErr(w, http.StatusBadGateway, "failed to read GitHub API response")
		return
	}

	if resp.StatusCode == http.StatusNotFound {
		payload, _ := json.Marshal(map[string]string{
			"error":       "release_not_found",
			"github_repo": repo,
			"html_url":    fmt.Sprintf("https://github.com/%s/releases", repo),
		})
		releaseCacheMu.Lock()
		releaseCache[cacheKey] = cachedRelease{fetchedAt: time.Now(), status: http.StatusNotFound, body: payload}
		releaseCacheMu.Unlock()

		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusNotFound)
		_, _ = w.Write(payload)
		return
	}

	if resp.StatusCode >= 400 {
		writeErr(w, resp.StatusCode, strings.TrimSpace(string(body)))
		return
	}

	releaseCacheMu.Lock()
	releaseCache[cacheKey] = cachedRelease{fetchedAt: time.Now(), status: http.StatusOK, body: body}
	releaseCacheMu.Unlock()

	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(body)
}
