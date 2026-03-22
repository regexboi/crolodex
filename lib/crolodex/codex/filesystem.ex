defmodule Crolodex.Codex.Filesystem do
  @moduledoc false

  @session_glob "sessions/*/*/*/*.jsonl"
  @archived_glob "archived_sessions/*.jsonl"
  @epoch ~U[1970-01-01 00:00:00Z]

  def load(root) do
    titles = load_titles(Path.join(root, "session_index.jsonl"))

    sessions =
      root
      |> session_paths()
      |> Task.async_stream(&build_summary(&1, root, titles),
        ordered: false,
        timeout: 30_000,
        max_concurrency: max(System.schedulers_online() * 4, 4)
      )
      |> Enum.reduce([], fn
        {:ok, {:ok, session}}, acc -> [session | acc]
        _other, acc -> acc
      end)
      |> Enum.sort_by(&DateTime.to_unix(&1.updated_at || &1.started_at || @epoch), :desc)

    %{
      sessions: sessions,
      by_id: Map.new(sessions, &{&1.id, &1}),
      projects:
        sessions |> Enum.map(& &1.project) |> Enum.reject(&blank?/1) |> Enum.uniq() |> Enum.sort()
    }
  end

  def filter_summaries(sessions, filters) do
    filters = Crolodex.Codex.normalize_filters(filters)
    query = downcase(filters["q"])
    project = filters["project"]
    include_archived = filters["include_archived"] == "true"
    start_date = parse_date(filters["start_date"])
    end_date = parse_date(filters["end_date"])

    Enum.filter(sessions, fn session ->
      matches_query?(session, query) and
        matches_project?(session, project) and
        matches_archived?(session, include_archived) and
        matches_date?(session, start_date, end_date)
    end)
  end

  def load_detail(summary) do
    entries =
      summary.path
      |> File.stream!([], :line)
      |> Stream.with_index(1)
      |> Enum.map(&parse_entry/1)

    {:ok,
     %{
       summary: summary,
       entries: entries,
       stats: %{
         total_entries: length(entries),
         message_entries: Enum.count(entries, &(&1.kind == "message")),
         reasoning_entries: Enum.count(entries, &(&1.kind == "reasoning")),
         tool_entries:
           Enum.count(entries, fn entry ->
             entry.kind in ["tool_call", "tool_result"]
           end)
       }
     }}
  rescue
    error in File.Error -> {:error, error.reason}
  end

  defp load_titles(path) do
    if File.exists?(path) do
      path
      |> File.stream!([], :line)
      |> Enum.reduce(%{}, fn line, acc ->
        with {:ok, %{"id" => id} = record} <- Jason.decode(line) do
          Map.put(acc, id, record)
        else
          _ -> acc
        end
      end)
    else
      %{}
    end
  end

  defp session_paths(root) do
    Path.wildcard(Path.join(root, @session_glob)) ++
      Path.wildcard(Path.join(root, @archived_glob))
  end

  defp build_summary(path, root, titles) do
    with [first_line | _] <- Enum.take(File.stream!(path, [], :line), 1),
         {:ok, %{"payload" => payload} = record} <- Jason.decode(first_line),
         id when is_binary(id) <- payload["id"] do
      title_record = Map.get(titles, id, %{})
      cwd = payload["cwd"]
      git = payload["git"] || %{}
      title = blank_to_nil(title_record["thread_name"]) || fallback_title(cwd, id)

      started_at =
        parse_datetime(payload["timestamp"]) || parse_datetime(record["timestamp"]) || @epoch

      updated_at = parse_datetime(title_record["updated_at"]) || started_at
      project = infer_project(cwd, git["repository_url"])

      {:ok,
       %{
         id: id,
         title: title,
         started_at: started_at,
         updated_at: updated_at,
         project: project,
         cwd: cwd,
         branch: blank_to_nil(stringify(git["branch"])),
         repository_url: blank_to_nil(stringify(git["repository_url"])),
         source:
           blank_to_nil(stringify(payload["source"])) ||
             blank_to_nil(stringify(payload["originator"])),
         originator: blank_to_nil(stringify(payload["originator"])),
         model_provider: blank_to_nil(stringify(payload["model_provider"])),
         cli_version: blank_to_nil(stringify(payload["cli_version"])),
         archived: String.contains?(path, "/archived_sessions/"),
         path: path,
         relative_path: Path.relative_to(path, root),
         search_blob:
           [
             title,
             project,
             cwd,
             stringify(git["branch"]),
             stringify(git["repository_url"]),
             stringify(payload["source"]),
             stringify(payload["originator"])
           ]
           |> Enum.reject(&blank?/1)
           |> Enum.join(" ")
           |> downcase()
       }}
    else
      _ -> {:error, :invalid_session}
    end
  end

  defp parse_entry({line, index}) do
    case Jason.decode(line) do
      {:ok, record} ->
        {kind, label, role, body, meta} = classify(record)

        %{
          id: "entry-#{index}",
          index: index,
          kind: kind,
          label: label,
          role: role,
          source: record["type"] || "unknown",
          timestamp: parse_datetime(record["timestamp"]),
          body:
            blank_to_nil(body) ||
              "No inline summary extracted. Open the raw payload for the full record.",
          meta: Enum.reject(meta, fn {_key, value} -> blank?(value) end),
          raw_json: Jason.encode!(sanitize(record), pretty: true)
        }

      _error ->
        %{
          id: "entry-#{index}",
          index: index,
          kind: "event",
          label: "Unreadable Event",
          role: "system",
          source: "decode_error",
          timestamp: nil,
          body: line,
          meta: [],
          raw_json: line
        }
    end
  end

  defp classify(%{"type" => "session_meta", "payload" => payload}) do
    git = payload["git"] || %{}

    {"meta", "Session Meta", "system",
     format_pairs([
       {"cwd", payload["cwd"]},
       {"branch", git["branch"]},
       {"repository", git["repository_url"]},
       {"source", payload["source"]},
       {"originator", payload["originator"]},
       {"provider", payload["model_provider"]},
       {"cli_version", payload["cli_version"]}
     ]), [{"session_id", payload["id"]}]}
  end

  defp classify(%{"type" => "turn_context", "payload" => payload}) do
    {"context", "Turn Context", "system",
     format_pairs([
       {"cwd", payload["cwd"]},
       {"approval", payload["approval_policy"]},
       {"model", payload["model"]},
       {"effort", payload["effort"]},
       {"summary", payload["summary"]},
       {"sandbox", get_in(payload, ["sandbox_policy", "mode"])}
     ]), []}
  end

  defp classify(%{"type" => "event_msg", "payload" => payload}) do
    classify_event(payload || %{})
  end

  defp classify(%{"type" => "response_item", "payload" => payload}) do
    classify_response(payload || %{})
  end

  defp classify(%{"type" => type, "payload" => payload}) do
    {"event", humanize(type), "system", payload |> sanitize() |> Jason.encode!(pretty: true), []}
  end

  defp classify(%{"type" => type}) do
    {"event", humanize(type), "system", "", []}
  end

  defp classify_event(%{"type" => "user_message"} = payload) do
    {"message", "User Message", "user", payload["message"], []}
  end

  defp classify_event(%{"type" => "agent_message"} = payload) do
    {"message", "Agent Message", "assistant", payload["message"], [{"phase", payload["phase"]}]}
  end

  defp classify_event(%{"type" => "agent_reasoning"} = payload) do
    {"reasoning", "Reasoning Trace", "assistant", payload["text"], []}
  end

  defp classify_event(%{"type" => "token_count"} = payload) do
    {"usage", "Token Count", "system",
     format_token_counts(payload["info"], payload["rate_limits"]), []}
  end

  defp classify_event(%{"type" => type} = payload) do
    {"event", humanize(type), "system", payload |> sanitize() |> Jason.encode!(pretty: true), []}
  end

  defp classify_response(%{"type" => "message"} = payload) do
    role = payload["role"] || "assistant"
    {"message", "#{humanize(role)} Message", role, extract_content(payload["content"]), []}
  end

  defp classify_response(%{"type" => "reasoning"} = payload) do
    {"reasoning", "Reasoning Trace", "assistant", extract_reasoning(payload), []}
  end

  defp classify_response(%{"type" => "function_call"} = payload) do
    {"tool_call", payload["name"] || "Tool Call", "tool", format_tool_call(payload["arguments"]),
     [{"call_id", payload["call_id"]}]}
  end

  defp classify_response(%{"type" => "function_call_output"} = payload) do
    {"tool_result", "Tool Output", "tool", format_tool_output(payload["output"]),
     [{"call_id", payload["call_id"]}]}
  end

  defp classify_response(%{"type" => "custom_tool_call"} = payload) do
    {"tool_call", payload["name"] || "Custom Tool Call", "tool",
     format_tool_call(payload["input"] || payload["arguments"]),
     [{"call_id", payload["call_id"]}]}
  end

  defp classify_response(%{"type" => "custom_tool_call_output"} = payload) do
    {"tool_result", "Custom Tool Output", "tool", format_tool_output(payload["output"]),
     [{"call_id", payload["call_id"]}]}
  end

  defp classify_response(%{"type" => type} = payload) do
    {"event", humanize(type), "system", payload |> sanitize() |> Jason.encode!(pretty: true), []}
  end

  defp extract_reasoning(payload) do
    payload["summary"]
    |> List.wrap()
    |> Enum.map(&extract_part_text/1)
    |> Enum.reject(&blank?/1)
    |> Enum.join("\n\n")
  end

  defp extract_content(content) do
    content
    |> List.wrap()
    |> Enum.map(&extract_part_text/1)
    |> Enum.reject(&blank?/1)
    |> Enum.join("\n\n")
  end

  defp extract_part_text(part) when is_binary(part), do: part

  defp extract_part_text(%{"text" => text}) when is_binary(text), do: text
  defp extract_part_text(%{"message" => message}) when is_binary(message), do: message
  defp extract_part_text(%{"output" => output}), do: format_tool_output(output)
  defp extract_part_text(%{"input" => input}), do: format_tool_call(input)
  defp extract_part_text(%{"content" => nested}), do: extract_content(nested)

  defp extract_part_text(part) when is_map(part) do
    part
    |> sanitize()
    |> Jason.encode!(pretty: true)
  end

  defp extract_part_text(part) when is_list(part), do: extract_content(part)
  defp extract_part_text(part), do: inspect(part, pretty: true, limit: 50)

  defp format_tool_call(nil), do: "No arguments recorded."

  defp format_tool_call(arguments) do
    format_jsonish(arguments)
  end

  defp format_tool_output(nil), do: "No output recorded."

  defp format_tool_output(output) do
    format_jsonish(output)
  end

  defp format_jsonish(value) when is_binary(value) do
    case Jason.decode(value) do
      {:ok, decoded} -> Jason.encode!(sanitize(decoded), pretty: true)
      _ -> value
    end
  end

  defp format_jsonish(value) when is_map(value) or is_list(value) do
    Jason.encode!(sanitize(value), pretty: true)
  end

  defp format_jsonish(value), do: inspect(value, pretty: true, limit: 50)

  defp format_token_counts(info, rate_limits) do
    total = get_in(info || %{}, ["total_token_usage"]) || %{}
    last = get_in(info || %{}, ["last_token_usage"]) || %{}

    format_pairs([
      {"last", format_usage(last)},
      {"total", format_usage(total)},
      {"context_window", get_in(info || %{}, ["model_context_window"])},
      {"primary_limit", format_rate_limit(get_in(rate_limits || %{}, ["primary"]))},
      {"secondary_limit", format_rate_limit(get_in(rate_limits || %{}, ["secondary"]))}
    ])
  end

  defp format_usage(usage) when usage == %{}, do: nil

  defp format_usage(usage) do
    [
      {"input", usage["input_tokens"]},
      {"cached", usage["cached_input_tokens"]},
      {"output", usage["output_tokens"]},
      {"reasoning", usage["reasoning_output_tokens"]},
      {"total", usage["total_tokens"]}
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Enum.map_join(", ", fn {key, value} -> "#{key}=#{value}" end)
  end

  defp format_rate_limit(nil), do: nil

  defp format_rate_limit(limit) do
    [
      {"used_percent", limit["used_percent"]},
      {"window_minutes", limit["window_minutes"]},
      {"resets_at", limit["resets_at"]}
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Enum.map_join(", ", fn {key, value} -> "#{key}=#{value}" end)
  end

  defp format_pairs(pairs) do
    pairs
    |> Enum.reject(fn {_key, value} -> blank?(value) end)
    |> Enum.map_join("\n", fn {key, value} -> "#{key}: #{value}" end)
  end

  defp infer_project(cwd, repository_url) do
    cond do
      is_binary(repository_url) and repository_url != "" ->
        repository_url
        |> String.trim_trailing(".git")
        |> String.split("/")
        |> List.last()

      is_binary(cwd) and cwd != "" ->
        Path.basename(cwd)

      true ->
        "unknown"
    end
  end

  defp fallback_title(cwd, id) do
    base = if blank?(cwd), do: "Session", else: Path.basename(cwd)
    "#{base} #{String.slice(id, 0, 8)}"
  end

  defp matches_query?(_session, ""), do: true
  defp matches_query?(session, query), do: String.contains?(session.search_blob, query)

  defp matches_project?(_session, ""), do: true
  defp matches_project?(session, project), do: session.project == project

  defp matches_archived?(_session, true), do: true
  defp matches_archived?(session, false), do: not session.archived

  defp matches_date?(_session, nil, nil), do: true

  defp matches_date?(session, start_date, end_date) do
    current_date =
      session.updated_at
      |> Kernel.||(session.started_at)
      |> DateTime.to_date()

    after_start? = is_nil(start_date) or Date.compare(current_date, start_date) != :lt
    before_end? = is_nil(end_date) or Date.compare(current_date, end_date) != :gt
    after_start? and before_end?
  end

  defp parse_datetime(nil), do: nil

  defp parse_datetime(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} -> datetime
      _ -> nil
    end
  end

  defp parse_datetime(_value), do: nil

  defp parse_date(""), do: nil

  defp parse_date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  defp parse_date(_value), do: nil

  defp sanitize(value), do: sanitize(value, nil)

  defp sanitize(map, _key) when is_map(map) do
    Map.new(map, fn {child_key, child_value} ->
      {child_key, sanitize(child_value, child_key)}
    end)
  end

  defp sanitize(list, key) when is_list(list), do: Enum.map(list, &sanitize(&1, key))

  defp sanitize(value, "encrypted_content") when is_binary(value) do
    "[encrypted content omitted: #{byte_size(value)} bytes]"
  end

  defp sanitize(value, _key) when is_binary(value) and byte_size(value) > 12_000 do
    keep = 6_000
    remainder = byte_size(value) - keep
    binary_part(value, 0, keep) <> "\n\n[truncated #{remainder} bytes]"
  end

  defp sanitize(value, _key), do: value

  defp humanize(value) when is_binary(value) do
    value
    |> String.replace("_", " ")
    |> String.split()
    |> Enum.map_join(" ", &String.capitalize/1)
  end

  defp humanize(value), do: inspect(value)

  defp blank?(value) when value in [nil, ""], do: true
  defp blank?(_value), do: false

  defp blank_to_nil(value) when value in [nil, ""], do: nil
  defp blank_to_nil(value), do: value

  defp stringify(nil), do: nil
  defp stringify(value) when is_binary(value), do: value
  defp stringify(value), do: Jason.encode!(sanitize(value))

  defp downcase(nil), do: ""
  defp downcase(value), do: value |> to_string() |> String.downcase()
end
