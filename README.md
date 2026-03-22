![Crolodex logo](./crolodex-logo.png)

# Crolodex

Crolodex is a filesystem-backed Codex session browser built with Elixir, Phoenix, and LiveView. It indexes local rollout logs, lets you filter by project and date, and opens full session transcripts without the overhead of a database or a background indexing service.

## Why Crolodex

Elixir is a strong fit for this kind of tool: it handles concurrent file parsing cleanly, keeps latency low under load, and makes real-time UI updates straightforward through LiveView. Crolodex is built for speed from the start: local files in, searchable session history out, no DB migrations, no persistence layer to maintain, and no extra operational drag.

If your data is already on disk, a database can be the slowest and least necessary part of the stack. Crolodex skips it entirely and leans on the BEAM for fast concurrent reads plus a responsive browser experience.

## Features

- Search local Codex sessions by title, path, branch, and source
- Filter by project, date range, and archived state
- Browse full session timelines including messages, reasoning traces, and tool calls
- Reload the index on demand from the UI
- Run entirely against local JSONL files with no database

## Stack

- Elixir
- Phoenix 1.8
- Phoenix LiveView
- Tailwind CSS
- Bandit

## Getting Started

1. Run `mix setup`
2. Start the server with `mix phx.server`
3. Open [`http://localhost:4000`](http://localhost:4000)

## Development Notes

- No database is required
- Session data is read directly from the filesystem
- The main browser UI lives in `lib/crolodex_web/live/session_browser_live.ex`

## Learn More

- Phoenix: https://www.phoenixframework.org/
- LiveView docs: https://hexdocs.pm/phoenix_live_view/Phoenix.LiveView.html
- Elixir: https://elixir-lang.org/
