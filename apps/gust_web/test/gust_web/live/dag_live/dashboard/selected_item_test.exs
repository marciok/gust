defmodule GustWeb.DagLive.Dashboard.SelectedItemTest do
  use ExUnit.Case, async: true

  alias Gust.Flows.Task
  alias GustWeb.DagLive.Dashboard.SelectedItem

  defp group(statuses), do: Enum.map(statuses, &%Task{status: &1})

  describe "status/1 for a group of mapped instances" do
    test "is running between pages of instances" do
      assert :running == SelectedItem.status(group([:succeeded, :created]))
      assert :running == SelectedItem.status(group([:skipped, :enqueued]))
    end

    test "is running while any instance is active, even after a failure" do
      assert :running == SelectedItem.status(group([:succeeded, :created, :failed]))
      assert :running == SelectedItem.status(group([:failed, :running]))
      assert :running == SelectedItem.status(group([:succeeded, :retrying]))
      assert :running == SelectedItem.status(group([:upstream_failed, :waiting]))
    end

    test "is created or enqueued before any instance starts" do
      assert :created == SelectedItem.status(group([:created, :created]))
      assert :enqueued == SelectedItem.status(group([:created, :enqueued]))
    end

    test "is failed once all are done and any failed" do
      assert :failed == SelectedItem.status(group([:succeeded, :failed, :upstream_failed]))
    end

    test "is upstream failed once all are done and any was" do
      assert :upstream_failed == SelectedItem.status(group([:succeeded, :upstream_failed]))
    end

    test "is skipped only when every instance was skipped" do
      assert :skipped == SelectedItem.status(group([:skipped, :skipped]))
      assert :succeeded == SelectedItem.status(group([:skipped, :succeeded]))
    end

    test "is succeeded once every instance succeeded" do
      assert :succeeded == SelectedItem.status(group([:succeeded, :succeeded]))
    end
  end

  describe "progress/1" do
    test "counts done instances, weighting run-history rows by status_count" do
      tasks = [
        %Task{status: :succeeded, status_count: 30},
        %Task{status: :failed, status_count: 2},
        %Task{status: :skipped, status_count: 1},
        %Task{status: :upstream_failed, status_count: 1},
        %Task{status: :running, status_count: 4},
        %Task{status: :created, status_count: 62}
      ]

      assert %{done: 34, total: 100} == SelectedItem.progress(tasks)
    end

    test "counts one instance per task without status_count" do
      assert %{done: 1, total: 2} == SelectedItem.progress(group([:succeeded, :running]))
    end
  end
end
