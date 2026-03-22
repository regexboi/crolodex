defmodule Crolodex.Codex do
  @moduledoc false

  alias Crolodex.Codex.Store

  def default_filters do
    %{
      "q" => "",
      "project" => "",
      "start_date" => "",
      "end_date" => "",
      "include_archived" => "true"
    }
  end

  def normalize_filters(params) when is_map(params) do
    params
    |> Enum.into(%{})
    |> Map.take(Map.keys(default_filters()))
    |> then(&Map.merge(default_filters(), &1))
    |> Map.update!("q", &normalize_text/1)
    |> Map.update!("project", &normalize_text/1)
    |> Map.update!("start_date", &normalize_text/1)
    |> Map.update!("end_date", &normalize_text/1)
    |> Map.update!("include_archived", fn value ->
      if truthy?(value), do: "true", else: "false"
    end)
  end

  def list_sessions(filters \\ default_filters()) do
    Store.list_sessions(normalize_filters(filters))
  end

  def get_session(id), do: Store.get_session(id)
  def reload, do: Store.reload()

  def filters_to_params(filters) do
    filters
    |> normalize_filters()
    |> Enum.reduce(%{}, fn
      {"q", ""}, acc -> acc
      {"project", ""}, acc -> acc
      {"start_date", ""}, acc -> acc
      {"end_date", ""}, acc -> acc
      {"include_archived", "true"}, acc -> acc
      {key, value}, acc -> Map.put(acc, key, value)
    end)
  end

  defp normalize_text(value) when is_list(value), do: value |> List.last() |> normalize_text()
  defp normalize_text(value), do: value |> to_string() |> String.trim()

  defp truthy?(value) when value in [true, "true", "1", 1, "on", "yes"], do: true
  defp truthy?(value) when is_list(value), do: value |> List.last() |> truthy?()
  defp truthy?(_value), do: false
end
