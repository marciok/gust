defmodule FlowsTest do
  use Gust.DataCase
  alias Gust.Flows
  import Gust.FlowsFixtures

  describe "dags" do
    alias Gust.Flows.Dag

    test "list_dags/0 returns all dags" do
      dag = dag_fixture()
      assert Flows.list_dags() == [dag]
    end

    test "create_dag/1 with valid data creates a dag" do
      valid_attrs = %{name: "some_name"}

      assert {:ok, %Dag{} = dag} = Flows.create_dag(valid_attrs)
      assert dag.name == "some_name"
    end

    test "create_dag/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Flows.create_dag(%{name: "invalid name"})
    end

    test "get_dag_by_name/1 return dag with name" do
      name = "my_name"
      dag = dag_fixture(%{name: name})
      assert Flows.get_dag_by_name(name) == dag
    end

    test "delete_run/1 deletes a run" do
      name = "my_name_for_dag_run"
      dag = dag_fixture(%{name: name})
      run = run_fixture(%{dag_id: dag.id})

      Flows.delete_run(run)

      assert [] = Flows.get_dag_with_runs!(dag.id).runs
    end

    test "delete_runs_on_dag/2 deletes only matching runs for the given dag" do
      dag = dag_fixture(%{name: "batch_delete_runs"})
      other_dag = dag_fixture(%{name: "batch_delete_other_runs"})
      run = run_fixture(%{dag_id: dag.id})
      other_run = run_fixture(%{dag_id: dag.id})
      ignored_run = run_fixture(%{dag_id: other_dag.id})

      assert {:ok, deleted_runs} =
               Flows.delete_runs_on_dag(dag.id, [run.id, other_run.id, ignored_run.id])

      assert Enum.map(deleted_runs, & &1.id) |> Enum.sort() == [run.id, other_run.id]
      assert [] = Flows.get_dag_with_runs!(dag.id).runs
      assert [^ignored_run] = Flows.get_dag_with_runs!(other_dag.id).runs
    end

    test "get_runs_on_dag/2 returns only matching runs for the given dag" do
      dag = dag_fixture(%{name: "get_runs_on_dag"})
      other_dag = dag_fixture(%{name: "get_runs_on_other_dag"})
      run = run_fixture(%{dag_id: dag.id})
      other_run = run_fixture(%{dag_id: dag.id})
      ignored_run = run_fixture(%{dag_id: other_dag.id})

      runs = Flows.get_runs_on_dag(dag.id, [run.id, other_run.id, ignored_run.id])

      assert Enum.map(runs, & &1.id) |> Enum.sort() == [run.id, other_run.id]
    end

    test "delete_dag!/1 delete dag" do
      name = "my_name"
      dag = dag_fixture(%{name: name})
      Flows.delete_dag!(dag)
      assert Flows.list_dags() == []
    end

    test "toggle_enabled/1 toggles the enabled field" do
      dag = dag_fixture(%{enabled: true})

      {:ok, updated_dag} = Flows.toggle_enabled(dag)

      assert updated_dag.enabled == false

      {:ok, toggled_back_dag} = Flows.toggle_enabled(updated_dag)

      assert toggled_back_dag.enabled == true
    end

    test "get_dag_with_runs!/1 return dag with runs" do
      name = "my_name"
      dag = dag_fixture(%{name: name})
      run = run_fixture(%{dag_id: dag.id})

      assert [^run] = Flows.get_dag_with_runs!(dag.id).runs
    end

    test "get_dags_with_recent_runs/2 loads each dag and its limited chronological runs" do
      dag = dag_fixture(%{name: "recent_runs"})
      other_dag = dag_fixture(%{name: "other_recent_runs"})

      oldest =
        run_fixture(%{dag_id: dag.id, status: :failed, inserted_at: ~N[2024-01-01 00:00:00]})

      middle =
        run_fixture(%{
          dag_id: dag.id,
          status: :succeeded,
          inserted_at: ~N[2024-01-02 00:00:00]
        })

      newest =
        run_fixture(%{dag_id: dag.id, status: :running, inserted_at: ~N[2024-01-03 00:00:00]})

      other_run = run_fixture(%{dag_id: other_dag.id, status: :enqueued})

      dags = Flows.get_dags_with_recent_runs([dag.id, other_dag.id], 2)
      loaded_dag = Enum.find(dags, &(&1.id == dag.id))
      loaded_other_dag = Enum.find(dags, &(&1.id == other_dag.id))

      assert Enum.map(loaded_dag.runs, & &1.id) == [middle.id, newest.id]
      assert Enum.map(loaded_dag.runs, & &1.status) == [:succeeded, :running]
      assert Enum.map(loaded_other_dag.runs, & &1.id) == [other_run.id]
      refute Enum.any?(loaded_dag.runs, &(&1.id == oldest.id))
    end

    test "get_dag_with_recent_runs/2 loads the named dag with limited chronological runs" do
      dag = dag_fixture(%{name: "named_recent_runs"})
      other_dag = dag_fixture(%{name: "other_named_recent_runs"})

      oldest =
        run_fixture(%{dag_id: dag.id, status: :failed, inserted_at: ~N[2024-01-01 00:00:00]})

      middle =
        run_fixture(%{
          dag_id: dag.id,
          status: :succeeded,
          inserted_at: ~N[2024-01-02 00:00:00]
        })

      newest =
        run_fixture(%{dag_id: dag.id, status: :running, inserted_at: ~N[2024-01-03 00:00:00]})

      _other_run = run_fixture(%{dag_id: other_dag.id, status: :enqueued})

      loaded_dag = Flows.get_dag_with_recent_runs(dag.name, 2)

      assert loaded_dag.id == dag.id
      assert Enum.map(loaded_dag.runs, & &1.id) == [middle.id, newest.id]
      assert Enum.map(loaded_dag.runs, & &1.status) == [:succeeded, :running]
      refute Enum.any?(loaded_dag.runs, &(&1.id == oldest.id))
    end

    test "get_dag_with_recent_runs/2 returns nil for an unknown name" do
      assert Flows.get_dag_with_recent_runs("missing_dag") == nil
    end

    test "delete_not_found_ids/1 with empty list returns {:ok, 0}" do
      dag = dag_fixture(%{name: "my_dag"})

      result = Flows.delete_not_found_ids([])

      assert result == {:ok, 0}

      assert Flows.list_dags() == [dag]
    end

    test "get_dag_with_statuses!/2 returns ordered runs with distinct task statuses" do
      name = "my_name"
      dag = dag_fixture(%{name: name})

      run_3 = run_fixture(%{dag_id: dag.id, inserted_at: ~N[2022-01-01 00:00:00]})
      run_2 = run_fixture(%{dag_id: dag.id, inserted_at: ~N[2021-01-01 00:00:00]})
      _run_1 = run_fixture(%{dag_id: dag.id, inserted_at: ~N[2020-01-01 00:00:00]})

      for {index, status} <- [{0, :succeeded}, {1, :succeeded}, {2, :running}] do
        task_fixture(%{
          run_id: run_2.id,
          name: "my_task",
          status: status,
          map_index: index,
          result: %{"large" => "result"}
        })
      end

      task_fixture(%{run_id: run_2.id, name: "other_task", status: :created})

      loaded_dag =
        Flows.get_dag_with_statuses!(name, limit: 2, offset: 0)

      assert Enum.map(loaded_dag.runs, & &1.id) == [run_3.id, run_2.id]

      loaded_run = Enum.find(loaded_dag.runs, &(&1.id == run_2.id))
      run_id = run_2.id

      assert loaded_run.tasks
             |> Enum.map(&{&1.run_id, &1.name, &1.status, &1.status_count})
             |> Enum.sort() ==
               [
                 {run_id, "my_task", :running, 1},
                 {run_id, "my_task", :succeeded, 2},
                 {run_id, "other_task", :created, 1}
               ]

      assert Enum.all?(loaded_run.tasks, &(is_nil(&1.id) and &1.result == %{}))
    end

    test "get_run_with_statuses!/1 returns the run with distinct task statuses" do
      dag = dag_fixture(%{name: "statuses"})
      run = run_fixture(%{dag_id: dag.id})

      for index <- 0..2 do
        task_fixture(%{run_id: run.id, name: "mapped", status: :succeeded, map_index: index})
      end

      loaded_run = Flows.get_run_with_statuses!(run.id)
      run_id = run.id

      assert [
               %Gust.Flows.Task{
                 run_id: ^run_id,
                 name: "mapped",
                 status: :succeeded,
                 status_count: 3,
                 id: nil
               }
             ] = loaded_run.tasks

      assert_raise Ecto.NoResultsError, fn -> Flows.get_run_with_statuses!(-1) end
    end

    test "get_dag_with_statuses!/2 loads an pinned run window" do
      dag = dag_fixture(%{name: "pinned_runs"})
      other_dag = dag_fixture(%{name: "other_pinned_runs"})

      older = run_fixture(%{dag_id: dag.id, inserted_at: ~N[2024-01-01 00:00:00]})
      same_time_older = run_fixture(%{dag_id: dag.id, inserted_at: ~N[2024-01-02 00:00:00]})
      pinn = run_fixture(%{dag_id: dag.id, inserted_at: ~N[2024-01-02 00:00:00]})
      newer = run_fixture(%{dag_id: dag.id, inserted_at: ~N[2024-01-03 00:00:00]})
      other_pinn = run_fixture(%{dag_id: other_dag.id})

      loaded_dag =
        Flows.get_dag_with_statuses!(dag.name,
          limit: 3,
          pinned_run_id: pinn.id
        )

      assert Enum.map(loaded_dag.runs, & &1.id) == [pinn.id, same_time_older.id, older.id]
      refute Enum.any?(loaded_dag.runs, &(&1.id == newer.id))

      assert_raise Ecto.NoResultsError, fn ->
        Flows.get_dag_with_statuses!(dag.name,
          limit: 3,
          pinned_run_id: other_pinn.id
        )
      end
    end

    test "get_dag_by_name_with_runs!/1 returns dag with runs honoring pagination" do
      dag = dag_fixture(%{name: "paginated"})
      other_dag = dag_fixture(%{name: "other"})

      run_newest = run_fixture(%{dag_id: dag.id, inserted_at: ~N[2023-01-01 00:00:00]})
      run_middle = run_fixture(%{dag_id: dag.id, inserted_at: ~N[2022-01-01 00:00:00]})
      run_oldest = run_fixture(%{dag_id: dag.id, inserted_at: ~N[2021-01-01 00:00:00]})

      _ignored_run = run_fixture(%{dag_id: other_dag.id, inserted_at: ~N[2024-01-01 00:00:00]})

      paged_dag = Flows.get_dag_by_name_with_runs!(dag.name, limit: 2, offset: 0)

      assert [run_newest.id, run_middle.id] ==
               Enum.map(paged_dag.runs, & &1.id)

      next_page = Flows.get_dag_by_name_with_runs!(dag.name, limit: 1, offset: 2)
      assert [run_oldest.id] == Enum.map(next_page.runs, & &1.id)
    end

    test "get_dag_by_name_with_runs!/1 filters runs by status" do
      dag = dag_fixture(%{name: "status_filtered"})

      failed_run = run_fixture(%{dag_id: dag.id, status: :failed})
      _succeeded_run = run_fixture(%{dag_id: dag.id, status: :succeeded})
      _created_run = run_fixture(%{dag_id: dag.id, status: :created})

      filtered_dag =
        Flows.get_dag_by_name_with_runs!(dag.name, limit: 30, offset: 0, status: :failed)

      assert [failed_run.id] == Enum.map(filtered_dag.runs, & &1.id)
    end

    test "get_dag_by_name_with_runs!/1 searches run parameter keys and values" do
      dag = dag_fixture(%{name: "params_filtered"})
      other_dag = dag_fixture(%{name: "other_params_filtered"})

      key_match = run_fixture(%{dag_id: dag.id, params: %{"CustomerReference" => "unrelated"}})
      value_match = run_fixture(%{dag_id: dag.id, params: %{"reference" => "CUSTOMER-42"}})
      _no_match = run_fixture(%{dag_id: dag.id, params: %{"reference" => "supplier-7"}})
      _other_dag_match = run_fixture(%{dag_id: other_dag.id, params: %{"customer" => "42"}})

      key_results =
        Flows.get_dag_by_name_with_runs!(dag.name,
          limit: 30,
          offset: 0,
          params_search: "customerreference"
        )

      value_results =
        Flows.get_dag_by_name_with_runs!(dag.name,
          limit: 30,
          offset: 0,
          params_search: "customer-42"
        )

      assert Enum.map(key_results.runs, & &1.id) == [key_match.id]
      assert Enum.map(value_results.runs, & &1.id) == [value_match.id]
    end

    test "run parameter search works with status, pagination, and counts" do
      dag = dag_fixture(%{name: "paginated_params_filtered"})

      oldest_match =
        run_fixture(%{
          dag_id: dag.id,
          status: :failed,
          params: %{"customer" => "match"},
          inserted_at: ~N[2021-01-01 00:00:00]
        })

      newest_match =
        run_fixture(%{
          dag_id: dag.id,
          status: :failed,
          params: %{"customer" => "MATCH"},
          inserted_at: ~N[2022-01-01 00:00:00]
        })

      _wrong_status =
        run_fixture(%{
          dag_id: dag.id,
          status: :succeeded,
          params: %{"customer" => "match"}
        })

      _wrong_params =
        run_fixture(%{dag_id: dag.id, status: :failed, params: %{"customer" => "other"}})

      first_page =
        Flows.get_dag_by_name_with_runs!(dag.name,
          limit: 1,
          offset: 0,
          status: :failed,
          params_search: "match"
        )

      second_page =
        Flows.get_dag_by_name_with_runs!(dag.name,
          limit: 1,
          offset: 1,
          status: :failed,
          params_search: "match"
        )

      assert Enum.map(first_page.runs, & &1.id) == [newest_match.id]
      assert Enum.map(second_page.runs, & &1.id) == [oldest_match.id]
      assert Flows.count_runs_on_dag(dag.id, :failed, "match") == 2
      assert Flows.count_runs_on_dag(dag.id, :failed, "missing") == 0
    end

    test "blank run parameter search does not filter runs" do
      dag = dag_fixture(%{name: "blank_params_filtered"})
      run = run_fixture(%{dag_id: dag.id, params: %{"customer" => "match"}})

      loaded_dag =
        Flows.get_dag_by_name_with_runs!(dag.name,
          limit: 30,
          offset: 0,
          params_search: "  "
        )

      assert Enum.map(loaded_dag.runs, & &1.id) == [run.id]
      assert Flows.count_runs_on_dag(dag.id, nil, "  ") == 1
    end

    test "get_dag_by_name_with_runs!/1 raises when required pagination options are missing" do
      dag = dag_fixture(%{name: "missing_required_opts"})

      assert_raise KeyError, fn ->
        Flows.get_dag_by_name_with_runs!(dag.name, offset: 0)
      end

      assert_raise KeyError, fn ->
        Flows.get_dag_by_name_with_runs!(dag.name, limit: 30)
      end
    end

    test "count_runs_on_dag/1 returns number of runs for given dag" do
      dag = dag_fixture(%{name: "count_me"})
      other_dag = dag_fixture(%{name: "do_not_count"})

      run_fixture(%{dag_id: dag.id})
      run_fixture(%{dag_id: dag.id})
      run_fixture(%{dag_id: other_dag.id})

      assert Flows.count_runs_on_dag(dag.id) == 2
      assert Flows.count_runs_on_dag(other_dag.id) == 1
    end

    test "count_runs_on_dag/2 counts only runs matching the given status" do
      dag = dag_fixture(%{name: "count_status"})

      run_fixture(%{dag_id: dag.id, status: :failed})
      run_fixture(%{dag_id: dag.id, status: :failed})
      run_fixture(%{dag_id: dag.id, status: :succeeded})

      assert Flows.count_runs_on_dag(dag.id, :failed) == 2
      assert Flows.count_runs_on_dag(dag.id, :succeeded) == 1
      assert Flows.count_runs_on_dag(dag.id, :created) == 0
    end
  end

  describe "run" do
    alias Gust.Flows.Run

    test "create_run/1 with valid data creates a run" do
      dag = dag_fixture(%{name: "some_name"})

      assert {:ok, %Run{} = run} = Flows.create_run(%{dag_id: dag.id})
      assert ^dag = (run |> Repo.preload(:dag)).dag
    end

    test "update_run_status/2 with valid data updates run" do
      dag = dag_fixture(%{name: "some_name"})

      new_status = :succeeded
      run = run_fixture(%{dag_id: dag.id})
      {:ok, %Run{status: status}} = Flows.update_run_status(run, new_status)
      assert status == new_status
    end

    test "update_runs_status/2 updates all runs and preserves their order" do
      dag = dag_fixture(%{name: "update_runs_status"})
      first_run = run_fixture(%{dag_id: dag.id})
      second_run = run_fixture(%{dag_id: dag.id})

      assert [
               %Run{id: first_id, status: :enqueued},
               %Run{id: second_id, status: :enqueued}
             ] = Flows.update_runs_status([first_run, second_run], :enqueued)

      assert first_id == first_run.id
      assert second_id == second_run.id
      assert Flows.get_run!(first_run.id).status == :enqueued
      assert Flows.get_run!(second_run.id).status == :enqueued
    end

    test "get_run!/1 returns the run by id" do
      dag = dag_fixture(%{name: "some_name"})
      %Run{id: id} = run_fixture(%{dag_id: dag.id})

      assert %Run{id: ^id} = Flows.get_run!(id)
    end

    test "get_run_with_tasks!/1 preloads the :tasks association" do
      dag = dag_fixture(%{name: "some_name"})
      %Run{id: id} = run_fixture(%{dag_id: dag.id})

      run = Flows.get_run_with_tasks!(id)

      assert Ecto.assoc_loaded?(run.tasks)
      assert is_list(run.tasks)
    end

    test "create_run/1 defaults params to empty map" do
      dag = dag_fixture(%{name: "default_params"})

      assert {:ok, %Run{} = run} = Flows.create_run(%{dag_id: dag.id})
      assert run.params == %{}
    end

    test "create_run/1 with params persists them" do
      dag = dag_fixture(%{name: "with_params"})
      params = %{"brand" => "ford", "year" => 2024}

      assert {:ok, %Run{} = run} = Flows.create_run(%{dag_id: dag.id, params: params})
      assert run.params == params

      fetched = Flows.get_run!(run.id)
      assert fetched.params == params
    end
  end

  describe "log" do
    test "get_log!/1" do
      dag = dag_fixture(%{name: "some_name"})
      run = run_fixture(%{dag_id: dag.id})
      task = task_fixture(%{run_id: run.id, name: "my_task"})

      log = log_fixture(%{task_id: task.id, content: "hello", level: "info", attempt: 1})

      assert ^log = Flows.get_log!(log.id)
    end

    test "get_logs/2 returns task logs and optionally filters by level" do
      dag = dag_fixture(%{name: "some_name"})
      run = run_fixture(%{dag_id: dag.id})
      task = task_fixture(%{run_id: run.id, name: "my_task"})
      other_task = task_fixture(%{run_id: run.id, name: "other_task"})

      info_log =
        log_fixture(%{task_id: task.id, content: "info", level: "info", attempt: 1})

      warn_log =
        log_fixture(%{task_id: task.id, content: "warn", level: "warn", attempt: 1})

      _other_log =
        log_fixture(%{task_id: other_task.id, content: "other", level: "info", attempt: 1})

      assert Enum.map(Flows.get_logs(task.id), & &1.id) == [info_log.id, warn_log.id]
      assert Enum.map(Flows.get_logs(task.id, "warn"), & &1.id) == [warn_log.id]
      assert Enum.map(Flows.get_logs(task.id, ""), & &1.id) == [info_log.id, warn_log.id]
    end

    test "get_logs_page/4 and count_logs/2 page and count logs, optionally by level" do
      dag = dag_fixture(%{name: "some_name"})
      run = run_fixture(%{dag_id: dag.id})
      task = task_fixture(%{run_id: run.id, name: "my_task"})

      [first, second, third] =
        for level <- ["info", "warn", "info"] do
          log_fixture(%{task_id: task.id, content: level, level: level, attempt: 1})
        end

      ids = fn logs -> Enum.map(logs, & &1.id) end

      assert ids.(Flows.get_logs_page(task.id, "", 1, 2)) == [first.id, second.id]
      assert ids.(Flows.get_logs_page(task.id, "", 2, 2)) == [third.id]
      assert ids.(Flows.get_logs_page(task.id, "info", 1, 1)) == [first.id]
      assert ids.(Flows.get_logs_page(task.id, "info", 2, 1)) == [third.id]

      assert Flows.count_logs(task.id) == {3, third.id}
      assert Flows.count_logs(task.id, "info") == {2, third.id}
      assert Flows.count_logs(task.id, "error") == {0, nil}
    end
  end

  describe "task" do
    alias Gust.Flows.Task

    test "create_task/1 with valid data creates a task" do
      dag = dag_fixture(%{name: "some_name"})
      run = run_fixture(%{dag_id: dag.id})
      task_name = "busted"

      assert {:ok, _task} = Flows.create_task(%{run_id: run.id, name: task_name})
    end

    test "update_task_status/2 with valid data updates task" do
      dag = dag_fixture(%{name: "some_name"})

      new_status = :succeeded
      run = run_fixture(%{dag_id: dag.id})
      task = task_fixture(%{run_id: run.id, name: "my_task"})

      {:ok, %Task{status: status}} = Flows.update_task_status(task, new_status)
      assert status == new_status
    end

    test "update_tasks_status/2 updates all tasks and preserves their order" do
      dag = dag_fixture(%{name: "update_tasks_status"})
      run = run_fixture(%{dag_id: dag.id})
      first_task = task_fixture(%{run_id: run.id, name: "first_task", status: :failed})
      second_task = task_fixture(%{run_id: run.id, name: "second_task", status: :failed})

      assert [
               %Task{id: first_id, status: :created},
               %Task{id: second_id, status: :created}
             ] = Flows.update_tasks_status([first_task, second_task], :created)

      assert first_id == first_task.id
      assert second_id == second_task.id
      assert Flows.get_task!(first_task.id).status == :created
      assert Flows.get_task!(second_task.id).status == :created
    end

    test "update_tasks_status/2 clears retry_at unless the new status is :retrying" do
      dag = dag_fixture(%{name: "update_tasks_status_retry"})
      run = run_fixture(%{dag_id: dag.id})
      retry_at = DateTime.add(DateTime.utc_now(), 30, :second)
      task = task_fixture(%{run_id: run.id, name: "retrying_task"})

      {:ok, task} = Flows.schedule_task_retry(task, retry_at)

      assert [%Task{status: :created, retry_at: nil}] =
               Flows.update_tasks_status([task], :created)

      assert %Task{status: :created, retry_at: nil} = Flows.get_task!(task.id)
    end

    test "schedule_task_retry/2 persists the next attempt and update_task_status/2 clears it" do
      dag = dag_fixture(%{name: "scheduled_task_retry"})
      run = run_fixture(%{dag_id: dag.id})
      task = task_fixture(%{run_id: run.id, name: "retrying_task"})
      retry_at = DateTime.add(DateTime.utc_now(), 30, :second)

      assert {:ok, %Task{status: :retrying, attempt: 1, retry_at: ^retry_at} = task} =
               Flows.schedule_task_retry(task, retry_at)

      assert {:ok, %Task{attempt: 2} = task} = Flows.update_task_attempt(task, task.attempt + 1)

      assert {:ok, %Task{status: :running, retry_at: nil}} =
               Flows.update_task_status(task, :running)

      assert %Task{status: :running, retry_at: nil} = Flows.get_task!(task.id)
    end

    test "update_task_result/2 persists the result without changing the error" do
      dag = dag_fixture(%{name: "update_task_result"})
      run = run_fixture(%{dag_id: dag.id})
      error = %{"message" => "keep me"}
      result = %{"value" => 42}
      task = task_fixture(%{run_id: run.id, name: "result_task", error: error})

      assert {:ok, %Task{result: ^result, error: ^error}} =
               Flows.update_task_result(task, result)

      assert %Task{result: ^result, error: ^error} = Flows.get_task!(task.id)
    end

    test "prepare_task_restart/1 clears execution state but preserves mapping identity" do
      dag = dag_fixture(%{name: "prepare_task_restart"})
      run = run_fixture(%{dag_id: dag.id})

      task =
        task_fixture(%{
          run_id: run.id,
          name: "mapped",
          map_index: 2,
          params: %{"item" => "keep"},
          status: :failed,
          result: %{"old" => "result"},
          error: %{"old" => "error"},
          attempt: 4,
          waiting_for: "old_wait",
          wait_satisfied_at: DateTime.utc_now()
        })

      assert {:ok,
              %Task{
                status: :created,
                result: %{},
                error: %{},
                attempt: 1,
                waiting_for: nil,
                wait_satisfied_at: nil,
                retry_at: nil,
                map_index: 2,
                params: %{"item" => "keep"}
              }} = Flows.prepare_task_restart(task)
    end

    test "update_task_params/2 updates task params" do
      dag = dag_fixture(%{name: "task_params_dag"})
      run = run_fixture(%{dag_id: dag.id})
      task = task_fixture(%{run_id: run.id, name: "param_task"})

      assert {:ok, %Task{params: %{"invoice_id" => "inv_123"}}} =
               Flows.update_task_params(task, %{"invoice_id" => "inv_123"})
    end

    test "get_task_with_logs!/1 returns the task with preloaded logs" do
      dag = dag_fixture(%{name: "some_name"})
      run = run_fixture(%{dag_id: dag.id})
      task = task_fixture(%{run_id: run.id, name: "my_task"})

      # attach a couple of logs to this task
      log1 = log_fixture(%{task_id: task.id, content: "hello", level: "info", attempt: 1})
      log2 = log_fixture(%{task_id: task.id, content: "bye", level: "warn", attempt: 1})
      task_id = task.id

      fetched = Flows.get_task_with_logs!(task.id)
      assert %Task{id: ^task_id} = fetched

      assert Enum.map(fetched.logs, & &1.id) |> MapSet.new() ==
               MapSet.new([log1.id, log2.id])
    end

    test "get_task_by_name_run!/2 returns the task by name/run or raises" do
      dag = dag_fixture(%{name: "some_name"})
      run = run_fixture(%{dag_id: dag.id})
      task = task_fixture(%{run_id: run.id, name: "target_task"})
      task_id = task.id

      assert %Task{id: ^task_id} = Flows.get_task_by_name_run!("target_task", run.id)

      assert_raise Ecto.NoResultsError, fn ->
        Flows.get_task_by_name_run!("missing_task", run.id)
      end
    end

    test "get_task_result_by_name_run!/2 returns the task result or raises" do
      dag = dag_fixture(%{name: "some_name"})
      run = run_fixture(%{dag_id: dag.id})
      task_fixture(%{run_id: run.id, name: "saved", result: %{"stdout" => "ok"}})
      task_fixture(%{run_id: run.id, name: "unsaved"})

      assert Flows.get_task_result_by_name_run!("saved", run.id) == %{"stdout" => "ok"}
      assert Flows.get_task_result_by_name_run!("unsaved", run.id) == %{}

      assert_raise Ecto.NoResultsError, fn ->
        Flows.get_task_result_by_name_run!("missing_task", run.id)
      end
    end

    test "get_task_by_name_run_with_logs/2 returns the task by name/run and preloads logs" do
      dag = dag_fixture(%{name: "some_name"})
      run = run_fixture(%{dag_id: dag.id})
      task = task_fixture(%{run_id: run.id, name: "target_task"})
      task_id = task.id

      # logs for the target task
      log_a = log_fixture(%{task_id: task.id, content: "A", level: "info", attempt: 1})
      log_b = log_fixture(%{task_id: task.id, content: "B", level: "debug", attempt: 2})

      # noise: another task + log that should not be included
      other_task = task_fixture(%{run_id: run.id, name: "other_task"})
      _other_log = log_fixture(%{task_id: other_task.id, content: "C", level: "warn", attempt: 1})

      fetched = Flows.get_task_by_name_run_with_logs("target_task", run.id)
      assert %Task{id: ^task_id} = fetched

      assert Enum.map(fetched.logs, & &1.id) |> MapSet.new() ==
               MapSet.new([log_a.id, log_b.id])

      debug_fetched = Flows.get_task_by_name_run_with_logs("target_task", run.id, "debug")
      assert %Task{id: ^task_id} = debug_fetched

      assert Enum.map(debug_fetched.logs, & &1.id) |> MapSet.new() ==
               MapSet.new([log_b.id])
    end

    test "get_task_by_name/3 returns task by name, run, and map index" do
      dag = dag_fixture(%{name: "some_name"})
      run = run_fixture(%{dag_id: dag.id})

      base_task = task_fixture(%{run_id: run.id, name: "mapped_task"})
      mapped_task = task_fixture(%{run_id: run.id, name: "mapped_task", map_index: 1})
      _other_task = task_fixture(%{run_id: run.id, name: "mapped_task", map_index: 2})

      assert %Task{id: id} = Flows.get_task_by_name("mapped_task", run.id, nil)
      assert id == base_task.id

      assert %Task{id: id} = Flows.get_task_by_name("mapped_task", run.id, 1)
      assert id == mapped_task.id

      assert is_nil(Flows.get_task_by_name("mapped_task", run.id, 99))
    end

    test "get_task_by_name/4 leaves out a result larger than max_result_bytes" do
      dag = dag_fixture(%{name: "some_name"})
      run = run_fixture(%{dag_id: dag.id})
      task_fixture(%{run_id: run.id, name: "mapped_task", map_index: 1, result: %{"a" => "b"}})

      assert %Task{result: %{"a" => "b"}, result_size: size} =
               Flows.get_task_by_name("mapped_task", run.id, 1, max_result_bytes: 100)

      assert %Task{result: nil, result_size: ^size} =
               Flows.get_task_by_name("mapped_task", run.id, 1, max_result_bytes: size - 1)
    end

    test "get_task!/2 loads the result only when it fits in max_result_bytes" do
      dag = dag_fixture(%{name: "some_name"})
      run = run_fixture(%{dag_id: dag.id})
      task = task_fixture(%{run_id: run.id, name: "big", result: %{"data" => "xyz"}})
      expected_size = byte_size(~s({"data": "xyz"}))

      assert %Task{result: %{"data" => "xyz"}, result_size: ^expected_size, name: "big"} =
               Flows.get_task!(task.id, max_result_bytes: expected_size)

      assert %Task{result: nil, result_size: ^expected_size, name: "big"} =
               Flows.get_task!(task.id, max_result_bytes: expected_size - 1)

      assert_raise Ecto.NoResultsError, fn ->
        Flows.get_task!(-1, max_result_bytes: 10)
      end
    end

    test "get_task_result_json/1 returns the result as pretty JSON text" do
      dag = dag_fixture(%{name: "some_name"})
      run = run_fixture(%{dag_id: dag.id})
      task = task_fixture(%{run_id: run.id, name: "saved", result: %{"stdout" => "ok"}})

      assert Flows.get_task_result_json(task.id) == ~s({\n    "stdout": "ok"\n})
      assert is_nil(Flows.get_task_result_json(-1))
    end

    test "reconcile_run_tasks/2 does not create duplicate task identities" do
      dag = dag_fixture(%{name: "reconcile_run_tasks_dag"})
      run = run_fixture(%{dag_id: dag.id})

      assert {:ok, [{:ok, %Task{id: task_id, name: "first"}}]} =
               Flows.reconcile_run_tasks(["first", "first"], run.id)

      assert {:ok, [{:ok, %Task{id: ^task_id, name: "first"}}]} =
               Flows.reconcile_run_tasks(["first"], run.id)

      assert [%Task{id: ^task_id}] =
               Flows.get_tasks_by_name("first", run.id)
    end

    test "get_tasks_by_name/3 orders instances and omits their payloads" do
      dag = dag_fixture()
      run = run_fixture(%{dag_id: dag.id})
      second = task_fixture(%{run_id: run.id, name: "first", map_index: 1, result: %{"a" => 1}})
      first = task_fixture(%{run_id: run.id, name: "first", map_index: 0, result: %{"a" => 1}})

      tasks = Flows.get_tasks_by_name("first", run.id, :omit_payloads)

      assert Enum.map(tasks, & &1.id) == [first.id, second.id]
      assert Enum.all?(tasks, &(&1.result == %{}))
    end

    test "get_run_with_tasks!/2 omits task payloads" do
      dag = dag_fixture()
      run = run_fixture(%{dag_id: dag.id})
      task = task_fixture(%{run_id: run.id, name: "first", result: %{"a" => 1}})
      task_id = task.id

      assert %{tasks: [%{id: ^task_id, result: result}]} =
               Flows.get_run_with_tasks!(run.id, :omit_payloads)

      assert result == %{}
    end

    test "get_task_statuses_by_name/2 returns only statuses for matching task instances" do
      dag = dag_fixture(%{name: "task_statuses_by_name_dag"})
      run = run_fixture(%{dag_id: dag.id})
      other_run = run_fixture(%{dag_id: dag.id})

      task_fixture(%{run_id: run.id, name: "first", status: :succeeded, map_index: 0})
      task_fixture(%{run_id: run.id, name: "first", status: :failed, map_index: 1})
      task_fixture(%{run_id: run.id, name: "second", status: :running})
      task_fixture(%{run_id: other_run.id, name: "first", status: :retrying})

      assert Flows.get_task_statuses_by_name("first", run.id) |> MapSet.new() ==
               MapSet.new([:succeeded, :failed])
    end

    test "get_task_statuses/1 returns statuses for the requested task IDs" do
      dag = dag_fixture(%{name: "task_statuses_dag"})
      run = run_fixture(%{dag_id: dag.id})

      succeeded = task_fixture(%{run_id: run.id, name: "first", status: :succeeded})
      failed = task_fixture(%{run_id: run.id, name: "second", status: :failed})
      _other = task_fixture(%{run_id: run.id, name: "other", status: :running})

      assert Flows.get_task_statuses(MapSet.new([succeeded.id, failed.id])) |> MapSet.new() ==
               MapSet.new([:succeeded, :failed])

      assert Flows.get_task_statuses([]) == []
    end

    test "reconcile_run_tasks/2 preserves requested and mapped-instance order" do
      dag = dag_fixture(%{name: "ordered_reconcile_run_tasks_dag"})
      run = run_fixture(%{dag_id: dag.id})

      second =
        task_fixture(%{run_id: run.id, name: "second", status: :running})

      first_0 =
        task_fixture(%{run_id: run.id, name: "first", map_index: 0})

      first_1 =
        task_fixture(%{run_id: run.id, name: "first", map_index: 1})

      assert {:ok,
              [
                {:ok, %Task{id: second_id, status: :created}},
                {:ok, %Task{id: first_0_id, map_index: 0}},
                {:ok, %Task{id: first_1_id, map_index: 1}}
              ]} = Flows.reconcile_run_tasks(["second", "first", "second"], run.id)

      assert second_id == second.id
      assert first_0_id == first_0.id
      assert first_1_id == first_1.id
    end

    test "task identity constraints reject duplicate unmapped and mapped tasks" do
      dag = dag_fixture(%{name: "unique_task_instances_dag"})
      run = run_fixture(%{dag_id: dag.id})

      task_fixture(%{run_id: run.id, name: "unmapped"})
      task_fixture(%{run_id: run.id, name: "mapped", map_index: 1})

      assert {:error, unmapped_changeset} =
               Flows.create_test_task(%{run_id: run.id, name: "unmapped"})

      assert "has already been taken" in errors_on(unmapped_changeset).run_id

      assert {:error, mapped_changeset} =
               Flows.create_test_task(%{run_id: run.id, name: "mapped", map_index: 1})

      assert "has already been taken" in errors_on(mapped_changeset).run_id
    end
  end

  describe "secret" do
    setup do
      name = "MY_DIRTY_LITTLE_SECRET"
      secret = secret_fixture(%{name: name, value: "do not tell", value_type: :string})
      %{secret: secret, name: name}
    end

    test "list_secrets/0", %{secret: secret} do
      assert [^secret] = Flows.list_secrets()
    end

    test "delete_secret/1", %{secret: secret} do
      Flows.delete_secret(secret)

      assert_raise Ecto.NoResultsError, fn -> Flows.get_secret!(secret.id) end
    end

    test "get_secret_by_name/1 return secret with name", %{secret: secret, name: name} do
      assert Flows.get_secret_by_name(name) == secret
    end

    test "get_secret_by_name!/1", %{secret: secret, name: name} do
      assert Flows.get_secret_by_name!(name) == secret
      assert_raise Ecto.NoResultsError, fn -> Flows.get_secret_by_name!("MISSING") end
    end

    test "get_secret!/1", %{secret: secret} do
      assert Flows.get_secret!(secret.id) == secret
    end

    test "update_secret/1", %{secret: secret} do
      new_value = "I told"
      Flows.update_secret(secret, %{value: new_value})
      assert ^new_value = Flows.get_secret!(secret.id).value
    end

    test "change_secret/2 returns a secret changeset", %{secret: secret} do
      changeset = Flows.change_secret(secret)

      assert %Ecto.Changeset{} = changeset
      assert changeset.data == secret
      assert changeset.valid?
    end

    test "change_secret/2 applies attribute changes without persisting", %{secret: secret} do
      attrs = %{value: "less secret"}
      old_value = secret.value

      changeset = Flows.change_secret(secret, attrs)

      assert changeset.valid?
      assert changeset.changes.value == "less secret"

      assert ^old_value = Flows.get_secret!(secret.id).value
    end
  end
end
