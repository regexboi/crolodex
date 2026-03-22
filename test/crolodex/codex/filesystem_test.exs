defmodule Crolodex.Codex.FilesystemTest do
  use ExUnit.Case, async: true

  alias Crolodex.Codex.Filesystem

  @fixture_root Path.expand("../../fixtures/codex", __DIR__)

  test "loads summaries with project metadata and stable sorting" do
    data = Filesystem.load(@fixture_root)

    assert Enum.map(data.sessions, & &1.id) == ["session-alpha", "session-beta", "session-gamma"]
    assert data.by_id["session-alpha"].title == "Alpha search trail"
    assert data.by_id["session-alpha"].project == "alpha"
    assert data.by_id["session-gamma"].archived
    assert data.projects == ["alpha", "beta", "gamma"]
  end

  test "filters by text, project, date, and archive visibility" do
    data = Filesystem.load(@fixture_root)

    filtered =
      Filesystem.filter_summaries(data.sessions, %{
        "q" => "search",
        "project" => "alpha",
        "start_date" => "2026-03-20",
        "end_date" => "2026-03-20",
        "include_archived" => "false"
      })

    assert Enum.map(filtered, & &1.id) == ["session-alpha"]

    visible =
      Filesystem.filter_summaries(data.sessions, %{
        "include_archived" => "false"
      })

    refute Enum.any?(visible, & &1.archived)
  end

  test "loads transcript detail with readable message and tool entries" do
    data = Filesystem.load(@fixture_root)

    {:ok, detail} = Filesystem.load_detail(data.by_id["session-alpha"])

    assert detail.stats.total_entries == 6
    assert detail.stats.message_entries == 2
    assert detail.stats.reasoning_entries == 1
    assert detail.stats.tool_entries == 2

    assert Enum.any?(detail.entries, fn entry ->
             entry.kind == "reasoning" and String.contains?(entry.body, "Planning the crawl")
           end)

    assert Enum.any?(detail.entries, fn entry ->
             entry.kind == "tool_call" and String.contains?(entry.body, "\"cmd\": \"ls -la\"")
           end)

    assert Enum.any?(detail.entries, fn entry ->
             entry.kind == "tool_result" and String.contains?(entry.body, "assets")
           end)
  end
end
