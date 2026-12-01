package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"
	"time"

	"server-master/internal/agent"
	"server-master/internal/alert"
	"server-master/internal/api"
	"server-master/internal/audit"
	"server-master/internal/auth"
	"server-master/internal/config"
	"server-master/internal/crypto"
	"server-master/internal/mcp"
	"server-master/internal/monitor"
	"server-master/internal/sshpool"
	"server-master/internal/store"
)

func main() {
	if len(os.Args) > 1 && os.Args[1] == "mcp-stdio" {
		runMCPStdio(os.Args[2:])
		return
	}

	args := os.Args[1:]
	if len(args) > 0 && args[0] == "serve" {
		args = args[1:]
	}
	runServe(args)
}

func runMCPStdio(args []string) {
	fs := flag.NewFlagSet("mcp-stdio", flag.ExitOnError)
	serverURL := fs.String("url", "http://127.0.0.1:8080", "Server Master base URL")
	token := fs.String("token", os.Getenv("SERVER_MASTER_MCP_TOKEN"), "MCP Bearer Token")
	_ = fs.Parse(args)

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if err := mcp.RunStdioBridge(ctx, *serverURL, *token); err != nil {
		log.Fatalf("mcp-stdio failed: %v", err)
	}
}

func runServe(args []string) {
	fs := flag.NewFlagSet("serve", flag.ExitOnError)
	listen := fs.String("listen", "", "HTTP listen address (default :8080)")
	dataDir := fs.String("data", "", "Data directory for SQLite & keys (default ./data)")
	_ = fs.Parse(args)

	cfg, err := config.Load(*listen, *dataDir)
	if err != nil {
		log.Fatalf("load config: %v", err)
	}

	st, err := store.Open(filepath.Join(cfg.DataDir, "server_master.db"))
	if err != nil {
		log.Fatalf("open sqlite: %v", err)
	}
	defer st.Close()
	if err := st.EnsureDefaultLocalServer(); err != nil {
		log.Printf("seed local server: %v", err)
	}

	cipher, err := crypto.NewCipher(cfg.MasterKey)
	if err != nil {
		log.Fatalf("init cipher: %v", err)
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	wsHub := api.NewWSHub()
	aud := audit.NewLogger(st)
	pool := sshpool.NewPool(st, cipher)
	defer pool.Close()
	ptyMgr := sshpool.NewPTYManager(ctx, pool)
	notifier := alert.NewNotifier(st, cipher, wsHub)
	alertEngine := alert.NewEngine(st, notifier)

	collector := monitor.NewCollector(st, pool, func(srv store.Server, sample *store.MetricsSample, online bool) {
		wsHub.BroadcastEvent("server_metrics", map[string]any{
			"server_id": srv.ID,
			"status":    srv.Status,
			"online":    online,
			"sample":    sample,
		})
		_ = alertEngine.EvaluateNow(ctx, srv, sample, online)
	})

	go collector.Start(ctx)
	go monitor.RunRollup(ctx, st)

	app := &api.App{
		St:          st,
		Cipher:      cipher,
		JWT:         auth.NewJWTManager(cfg.JWTSecret),
		Audit:       aud,
		Pool:        pool,
		PTYMgr:      ptyMgr,
		Collector:   collector,
		AlertEngine: alertEngine,
		Notifier:    notifier,
		WSHub:       wsHub,
		AgentRunner: agent.NewRunner(st, cipher, pool, ptyMgr, aud),
		MCPServer:   mcp.NewServer(st, pool, aud),
	}

	srv := &http.Server{
		Addr:              cfg.ListenAddr,
		Handler:           app.Router(),
		ReadHeaderTimeout: 10 * time.Second,
	}

	go func() {
		log.Printf("Server Master listening on %s (data dir: %s)", cfg.ListenAddr, cfg.DataDir)
		if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			log.Fatalf("http server error: %v", err)
		}
	}()

	<-ctx.Done()
	fmt.Println("\nShutting down Server Master...")
	shutCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = srv.Shutdown(shutCtx)
}
