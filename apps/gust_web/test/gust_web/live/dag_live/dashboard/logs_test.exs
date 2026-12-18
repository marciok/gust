defmodule GustWeb.DagLive.Dashboard.LogsTest do
  use ExUnit.Case, async: true

  alias Gust.Flows.Log
  alias Gust.Flows.Run
  alias GustWeb.DagLive.Dashboard.Logs

  defp paging(attrs),
    do: Map.merge(%{level: "", page: 1, total: 1, count: 0, size: 2, last_id: nil}, attrs)

  describe "add/2" do
    test "inserts a log on the latest page while it has room" do
      log = %Log{level: "info"}

      assert {%{count: 2, total: 1, page: 1}, {:insert, ^log}} =
               Logs.add(paging(%{count: 1}), log)
    end

    test "follows to a new page when the latest page is full" do
      log = %Log{level: "info"}

      assert {%{count: 3, total: 2, page: 2}, {:reset, [^log]}} =
               Logs.add(paging(%{count: 2}), log)
    end

    test "only counts a log while an older page is shown" do
      assert {%{count: 5, total: 3, page: 1}, :none} =
               Logs.add(paging(%{count: 4, total: 2}), %Log{level: "info"})
    end

    test "ignores a log the loaded page already counted" do
      paging = paging(%{count: 2, last_id: 7})

      assert {^paging, :none} = Logs.add(paging, %Log{id: 7, level: "info"})
      assert {^paging, :none} = Logs.add(paging, %Log{id: 6, level: "info"})

      assert {%{count: 3, last_id: 8}, {:reset, _logs}} =
               Logs.add(paging, %Log{id: 8, level: "info"})
    end

    test "ignores a log outside the level filter" do
      paging = paging(%{level: "warn", count: 1})

      assert {^paging, :none} = Logs.add(paging, %Log{level: "info"})
      assert {%{count: 2}, {:insert, _log}} = Logs.add(paging, %Log{level: "warn"})
    end
  end

  describe "load/3" do
    test "has no logs for items other than a task" do
      assert {[], %{count: 0, total: 1, page: 1}} = Logs.load(%Run{}, "", nil)
      assert {[], %{count: 0}} = Logs.load(nil, "", 4)
    end
  end
end
