defmodule CrolodexWeb.SessionBrowserLive do
  use CrolodexWeb, :live_view

  alias Crolodex.Codex

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:filters, Codex.default_filters())
     |> assign(:listing, %{root: "", projects: [], total_count: 0, visible_count: 0, sessions: []})
     |> assign(:selected_id, nil)
     |> assign(:selected_detail, nil)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filters = Codex.normalize_filters(params)
    listing = Codex.list_sessions(filters)
    selected_id = params["session_id"]
    selected_detail = load_selected_detail(selected_id)

    {:noreply,
     socket
     |> assign(:page_title, page_title(selected_detail))
     |> assign(:filters, filters)
     |> assign(:listing, listing)
     |> assign(:selected_id, selected_id)
     |> assign(:selected_detail, selected_detail)}
  end

  @impl true
  def handle_event("filters", params, socket) do
    filters = Codex.normalize_filters(params)
    listing = Codex.list_sessions(filters)
    selected_id = retained_session_id(socket.assigns.selected_id, listing.sessions)

    {:noreply, push_patch(socket, to: browser_path(selected_id, filters))}
  end

  def handle_event("reload", _params, socket) do
    :ok = Codex.reload()

    {:noreply,
     socket
     |> put_flash(:info, "Session index refreshed.")
     |> push_patch(to: browser_path(socket.assigns.selected_id, socket.assigns.filters))}
  end

  defp load_selected_detail(nil), do: nil

  defp load_selected_detail(id) do
    case Codex.get_session(id) do
      {:ok, detail} -> detail
      _ -> nil
    end
  end

  defp retained_session_id(current_id, sessions) do
    ids = MapSet.new(Enum.map(sessions, & &1.id))

    cond do
      is_nil(current_id) -> nil
      current_id && MapSet.member?(ids, current_id) -> current_id
      true -> first_session_id(sessions)
    end
  end

  defp first_session_id([session | _]), do: session.id
  defp first_session_id([]), do: nil

  defp browser_path(nil, filters) do
    ~p"/?#{Codex.filters_to_params(filters)}"
  end

  defp browser_path(session_id, filters) do
    ~p"/sessions/#{session_id}?#{Codex.filters_to_params(filters)}"
  end

  defp page_title(nil), do: "Crolodex"
  defp page_title(detail), do: "#{detail.summary.title} | Crolodex"

  defp format_datetime(nil), do: "unknown"

  defp format_datetime(datetime) do
    Calendar.strftime(datetime, "%Y-%m-%d %H:%M:%S UTC")
  end

  defp format_compact_datetime(nil), do: "unknown"

  defp format_compact_datetime(datetime) do
    Calendar.strftime(datetime, "%b %d %H:%M")
  end

  defp entry_accent("message"), do: "entry-message"
  defp entry_accent("reasoning"), do: "entry-reasoning"
  defp entry_accent("tool_call"), do: "entry-tool-call"
  defp entry_accent("tool_result"), do: "entry-tool-result"
  defp entry_accent("usage"), do: "entry-usage"
  defp entry_accent("context"), do: "entry-context"
  defp entry_accent("meta"), do: "entry-meta"
  defp entry_accent(_kind), do: "entry-event"

  attr :session, :map, required: true
  attr :selected_id, :string, default: nil
  attr :filters, :map, required: true

  defp session_row(assigns) do
    ~H"""
    <.link
      patch={browser_path(@session.id, @filters)}
      class={["session-row", @selected_id == @session.id && "is-selected"]}
    >
      <div class="session-row-top">
        <span class="session-project">{@session.project}</span>
        <span class="session-time">{format_compact_datetime(@session.updated_at)}</span>
      </div>
      <h3>{@session.title}</h3>
      <p class="session-path">{@session.cwd || @session.relative_path}</p>
      <div class="session-tags">
        <span :if={@session.branch}>{@session.branch}</span>
        <span :if={@session.source}>{@session.source}</span>
        <span :if={@session.archived}>archived</span>
      </div>
    </.link>
    """
  end

  attr :entry, :map, required: true

  defp timeline_entry(assigns) do
    ~H"""
    <article class={["timeline-entry", entry_accent(@entry.kind)]}>
      <div class="entry-rail">
        <span class="entry-dot"></span>
      </div>
      <div class="entry-main">
        <div class="entry-head">
          <div class="entry-labels">
            <span class="entry-label">{@entry.label}</span>
            <span class="entry-source">{@entry.source}</span>
            <span :if={@entry.role} class="entry-role">{@entry.role}</span>
          </div>
          <time class="entry-time">{format_datetime(@entry.timestamp)}</time>
        </div>
        <pre class="entry-body">{@entry.body}</pre>
        <div :if={@entry.meta != []} class="entry-meta-list">
          <span :for={{key, value} <- @entry.meta} class="entry-meta-pill">{key}: {value}</span>
        </div>
        <details class="entry-raw">
          <summary>Raw record</summary>
          <pre>{@entry.raw_json}</pre>
        </details>
      </div>
    </article>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <main class="browser-shell">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <section class="app-frame">
        <aside class="session-rail">
          <div class="rail-brand">
            <p class="eyebrow">Filesystem-backed Codex session browser</p>
            <h1>Crolodex</h1>
            <p class="rail-copy">
              Read every local rollout with search, project filters, and a transcript that preserves tool calls and reasoning traces.
            </p>
          </div>

          <form id="filters" phx-change="filters" class="filter-form">
            <label>
              <span>Search</span>
              <input
                type="search"
                name="q"
                value={@filters["q"]}
                placeholder="title, path, branch"
                phx-debounce="300"
              />
            </label>

            <label>
              <span>Project</span>
              <select name="project">
                <option value="">All projects</option>
                <option
                  :for={project <- @listing.projects}
                  value={project}
                  selected={project == @filters["project"]}
                >
                  {project}
                </option>
              </select>
            </label>

            <div class="filter-grid">
              <label>
                <span>Start</span>
                <input type="date" name="start_date" value={@filters["start_date"]} />
              </label>

              <label>
                <span>End</span>
                <input type="date" name="end_date" value={@filters["end_date"]} />
              </label>
            </div>

            <label class="checkbox-field">
              <input type="hidden" name="include_archived" value="false" />
              <input
                type="checkbox"
                name="include_archived"
                value="true"
                checked={@filters["include_archived"] == "true"}
              />
              <span>Include archived sessions</span>
            </label>
          </form>

          <div class="rail-toolbar">
            <div class="rail-stats">
              <span>{@listing.visible_count} visible</span>
              <span>{@listing.total_count} indexed</span>
            </div>
            <button type="button" phx-click="reload">Refresh index</button>
          </div>

          <div class="session-list">
            <.session_row
              :for={session <- @listing.sessions}
              session={session}
              selected_id={@selected_id}
              filters={@filters}
            />
            <div :if={@listing.sessions == []} class="empty-rail">
              No sessions matched these filters.
            </div>
          </div>
        </aside>

        <section class="workspace">
          <%= if @selected_detail do %>
            <header class="workspace-header">
              <div>
                <p class="eyebrow">{@selected_detail.summary.project}</p>
                <h2>{@selected_detail.summary.title}</h2>
                <p class="workspace-copy">
                  {@selected_detail.summary.cwd || @selected_detail.summary.relative_path}
                </p>
              </div>

              <div class="workspace-stats">
                <div>
                  <strong>{@selected_detail.stats.total_entries}</strong>
                  <span>events</span>
                </div>
                <div>
                  <strong>{@selected_detail.stats.message_entries}</strong>
                  <span>messages</span>
                </div>
                <div>
                  <strong>{@selected_detail.stats.reasoning_entries}</strong>
                  <span>reasoning</span>
                </div>
                <div>
                  <strong>{@selected_detail.stats.tool_entries}</strong>
                  <span>tool I/O</span>
                </div>
              </div>
            </header>

            <section class="workspace-meta">
              <div>
                <span>Updated</span>
                <strong>{format_datetime(@selected_detail.summary.updated_at)}</strong>
              </div>
              <div>
                <span>Started</span>
                <strong>{format_datetime(@selected_detail.summary.started_at)}</strong>
              </div>
              <div>
                <span>Branch</span>
                <strong>{@selected_detail.summary.branch || "none"}</strong>
              </div>
              <div>
                <span>Source</span>
                <strong>{@selected_detail.summary.source || "unknown"}</strong>
              </div>
              <div>
                <span>Provider</span>
                <strong>{@selected_detail.summary.model_provider || "unknown"}</strong>
              </div>
              <div>
                <span>File</span>
                <strong>{@selected_detail.summary.relative_path}</strong>
              </div>
            </section>

            <section class="workspace-transcript">
              <.timeline_entry :for={entry <- @selected_detail.entries} entry={entry} />
            </section>
          <% else %>
            <div class="workspace-empty">
              <p class="eyebrow">No session selected</p>
              <h2>Point Crolodex at a Codex home and pick a transcript.</h2>
              <p>
                The browser is reading from <code>{@listing.root}</code>. Set `CROLODEX_CODEX_ROOT` if you want a different session store.
              </p>
            </div>
          <% end %>
        </section>
      </section>
    </main>
    """
  end
end
