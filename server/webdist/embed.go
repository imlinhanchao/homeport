package webdist

import "embed"

// DistFS embeds the built Vue 3 Web SPA static assets.
//
//go:embed all:dist
var DistFS embed.FS
