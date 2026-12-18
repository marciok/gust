defmodule GustWeb.DagLive.Dashboard.Logs do
  @moduledoc """
  Pages the selected item's logs in the database, so the dashboard only ever
  holds one page. Only tasks have logs; any other item has none.

  The paging state is a map of `level`, `page`, `total` pages, `count` of logs,
  page `size` and `last_id`, the largest log id counted.

  Log notifications can be queued while a page loads, for logs the load
  already counted. `add/2` ignores logs whose id isn't past `last_id`, so they
  aren't counted twice. A task's logs are written by its own process, so ids
  grow in the order logs are written.
  """

  alias Gust.Flows
  alias Gust.Flows.Log
  alias Gust.Flows.Task
  alias GustWeb.Pagination

  @default_page_size 100

  @doc """
  How many logs the dashboard lists per page. Configure with
  `config :gust_web, :log_page_size, 100`.
  """
  def page_size, do: Application.get_env(:gust_web, :log_page_size, @default_page_size)

  @doc """
  Loads a page of `item`'s logs at `level` (`""` for every level). A `nil`
  page opens the latest page, so a running task shows its newest logs.
  Returns `{logs, paging}`.
  """
  def load(item, level, page) do
    size = page_size()
    {count, last_id} = count(item, level)
    total = Pagination.total_pages(count, size)
    page = min(page || total, total)

    {fetch(item, level, page, size),
     %{level: level, page: page, total: total, count: count, size: size, last_id: last_id}}
  end

  @doc """
  Adds a log that arrived live. On the latest page the view follows new logs,
  moving to a new page when the current one fills up; on an older page only
  the count changes. Logs outside the level filter, or already counted, are
  ignored.

  Returns the new paging and what to do with the stream: `{:insert, log}`,
  `{:reset, [log]}` or `:none`.
  """
  def add(%{level: level} = paging, %Log{level: log_level}) when level not in ["", log_level],
    do: {paging, :none}

  def add(%{last_id: last_id} = paging, %Log{id: id}) when is_integer(last_id) and id <= last_id,
    do: {paging, :none}

  def add(%{page: page, total: total, count: count, size: size} = paging, %Log{} = log) do
    count = count + 1
    new_total = Pagination.total_pages(count, size)
    paging = %{paging | count: count, total: new_total, last_id: log.id}

    cond do
      page != total -> {paging, :none}
      new_total == total -> {paging, {:insert, log}}
      true -> {%{paging | page: new_total}, {:reset, [log]}}
    end
  end

  defp count(%Task{id: id}, level), do: Flows.count_logs(id, level)
  defp count(_item, _level), do: {0, nil}

  defp fetch(%Task{id: id}, level, page, size), do: Flows.get_logs_page(id, level, page, size)
  defp fetch(_item, _level, _page, _size), do: []
end
