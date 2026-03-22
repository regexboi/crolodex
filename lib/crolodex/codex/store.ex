defmodule Crolodex.Codex.Store do
  @moduledoc false

  use GenServer

  alias Crolodex.Codex.Filesystem

  @timeout 60_000

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  def list_sessions(filters) do
    GenServer.call(__MODULE__, {:list_sessions, filters}, @timeout)
  end

  def get_session(id) do
    GenServer.call(__MODULE__, {:get_session, id}, @timeout)
  end

  def reload do
    GenServer.call(__MODULE__, :reload, @timeout)
  end

  @impl true
  def init(_opts) do
    root = codex_root()
    {:ok, load_state(root)}
  end

  @impl true
  def handle_call({:list_sessions, filters}, _from, state) do
    sessions = Filesystem.filter_summaries(state.sessions, filters)

    {:reply,
     %{
       root: state.root,
       projects: state.projects,
       total_count: length(state.sessions),
       visible_count: length(sessions),
       sessions: sessions
     }, state}
  end

  def handle_call({:get_session, id}, _from, state) do
    cond do
      not is_binary(id) or id == "" ->
        {:reply, {:error, :not_found}, state}

      detail = state.detail_cache[id] ->
        {:reply, {:ok, detail}, state}

      summary = state.by_id[id] ->
        case Filesystem.load_detail(summary) do
          {:ok, detail} ->
            new_state = put_in(state.detail_cache[id], detail)
            {:reply, {:ok, detail}, new_state}

          {:error, reason} ->
            {:reply, {:error, reason}, state}
        end

      true ->
        {:reply, {:error, :not_found}, state}
    end
  end

  def handle_call(:reload, _from, state) do
    new_state = load_state(state.root)
    {:reply, :ok, new_state}
  end

  defp load_state(root) do
    data =
      if File.dir?(root),
        do: Filesystem.load(root),
        else: %{sessions: [], by_id: %{}, projects: []}

    Map.merge(data, %{root: root, detail_cache: %{}})
  end

  defp codex_root do
    Application.get_env(:crolodex, :codex_root, Path.expand("~/.codex"))
  end
end
