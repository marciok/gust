defmodule GustWeb.DagLiveDashboardTest do
  alias Gust.DAG.Definition
  alias Gust.Flows
  alias GustWeb.DagLive.Dashboard
  use GustWeb.ConnCase

  import Phoenix.LiveViewTest
  import Gust.FlowsFixtures
  import Mox

  setup :verify_on_exit!

  @mock_mod MockDagMod
  @schedule_option "* * * * *"
  @code """
    # Hello World!
  """
  @other_task "other_task"
  @tasks %{
    "sum_41" => %{
      upstream: MapSet.new(["bye"]),
      downstream: MapSet.new([@other_task])
    }
  }

  describe "Index" do
    setup %{conn: conn} = context do
      dag_name = "my_valid_dag"
      dag = dag_fixture(%{name: dag_name})
      dag_id = dag.id
      run = run_fixture(%{dag_id: dag_id})
      task_name = "sum_41"

      task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          inserted_at: ~U[2024-11-07 19:03:37Z],
          updated_at: ~U[2024-11-07 19:03:37Z]
        })

      dag_folder = System.tmp_dir!()
      extension = Map.get(context, :code_extension, ".ex")
      dag_file = "#{dag_folder}/show_dag_code#{extension}"

      File.write!(dag_file, @code)

      dag_def = %Definition{
        name: dag_name,
        mod: MockDagMod,
        task_list: [task.name, @other_task],
        stages: [[task.name]],
        tasks: @tasks,
        options: [schedule: @schedule_option],
        file_path: dag_file
      }

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 2, fn ^dag_id ->
        {:ok, dag_def}
      end)

      on_exit(fn -> File.rm_rf!(dag_file) end)

      %{conn: conn, dag: dag, run: run, task: task, dag_def: dag_def, dag_file: dag_file}
    end

    test "renders run and task status cells", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, dashboard_live, html} = live(conn, ~g"/dags/#{dag.name}/dashboard")

      assert html =~ dag.name

      assert has_element?(
               dashboard_live,
               ".table-viewport.max-w-full.overflow-x-auto #run_history"
             )

      assert has_element?(dashboard_live, "#run-status-cell-#{run.id}.task-grid-cell")
      assert has_element?(dashboard_live, "##{task.name}-at-run-#{run.id}.task-grid-cell")
    end

    test "error on dag definition", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      result = %{"less_than_jake" => "Sleep It Off"}
      Flows.update_task_result(task, result)

      live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, fn _dag_id ->
        {:error, {}}
      end)

      assert {:error,
              {:live_redirect,
               %{to: "/dags", flash: %{"warning" => "Syntax error! on my_valid_dag"}}}} =
               live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")
    end

    test "clicking run-status-cell navigates to run details", %{
      conn: conn,
      dag: dag,
      run: run
    } do
      {:ok, dashboard_live, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard")

      run_id = run.id

      dashboard_live
      |> element("#runs-#{run_id} a[href='/dags/#{dag.name}/dashboard?run_id=#{run_id}&page=1']")
      |> render_click()

      assert_redirect dashboard_live, ~g"/dags/#{dag.name}/dashboard?run_id=#{run_id}&page=1", 30
    end

    test "run details", %{
      conn: conn,
      dag: dag,
      run: run
    } do
      run_id = run.id
      {:ok, dashboard_live, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run_id}")

      assert has_element?(dashboard_live, ".breadcrumbs")
      assert render(element(dashboard_live, "#selected-item-title")) =~ "Run #{run.id}"
      assert render(element(dashboard_live, "#selected-item #ID")) =~ "#{run.id}"
    end

    test "run title links to its DAG", %{conn: conn, dag: dag, run: run} do
      {:ok, dashboard_live, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}")

      assert dashboard_live |> element("#selected-item-label") |> render() =~ "Run #{run.id}"
      assert dashboard_live |> element("#selected-item-parent-link") |> render_click()
      assert_redirect dashboard_live, ~g"/dags/#{dag.name}/dashboard?page=1"
    end

    test "task title links to its run", %{conn: conn, dag: dag, run: run, task: task} do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      assert dashboard_live |> element("#selected-item-label") |> render() =~ task.name

      assert dashboard_live |> element("#selected-item-parent-link") |> render() =~
               "Run #{run.id}"

      assert dashboard_live |> element("#selected-item-parent-link") |> render_click()
      assert_redirect dashboard_live, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&page=1"
    end

    test "mapped task titles link to their closest parent", %{
      conn: conn,
      dag: dag,
      run: run,
      dag_def: dag_def
    } do
      task_fixture(%{run_id: run.id, name: "mapped", map_index: 0})
      task_fixture(%{run_id: run.id, name: "mapped", map_index: 3})
      dag_id = dag.id

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 2, fn ^dag_id -> {:ok, dag_def} end)

      {:ok, group_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=mapped")

      assert group_live |> element("#selected-item-label") |> render() =~ "mapped"
      assert group_live |> element("#selected-item-parent-link") |> render() =~ "Run #{run.id}"

      {:ok, instance_live, _html} =
        live(
          conn,
          ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=mapped&task_index=3"
        )

      assert instance_live |> element("#selected-item-label") |> render() =~ "[3]"
      assert instance_live |> element("#selected-item-parent-link") |> render() =~ "mapped"
      assert instance_live |> element("#selected-item-parent-link") |> render_click()

      assert_redirect instance_live,
                      ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=mapped&page=1"
    end

    test "only shows the retry tooltip while the selected task is awaiting its retry", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      retry_at = DateTime.add(DateTime.utc_now(), 30, :second)
      {:ok, retrying_task} = Flows.schedule_task_retry(task, retry_at)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      assert has_element?(
               dashboard_live,
               "#status-badge-container.tooltip.tooltip-open[data-tip]"
             )

      {:ok, _failed_task} = Flows.update_task_status(retrying_task, :failed)
      Gust.PubSub.broadcast_run_status(run.id, :failed, retrying_task.id)

      refute has_element?(dashboard_live, "#status-badge-container.tooltip")
      refute has_element?(dashboard_live, "#status-badge-container[data-tip]")
    end

    test "does not add a retry tooltip to another task status", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      refute has_element?(dashboard_live, "#status-badge-container.tooltip")
      refute has_element?(dashboard_live, "#status-badge-container[data-tip]")
    end

    test "pinned run details load the selected run into history", %{
      conn: conn,
      dag: dag,
      run: run
    } do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      newer_runs =
        for seconds <- 1..30 do
          run_fixture(%{
            dag_id: dag.id,
            inserted_at: DateTime.add(now, seconds, :second)
          })
        end

      {:ok, dashboard_live, _html} =
        live(
          conn,
          ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&pinned_run_id=#{run.id}"
        )

      assert has_element?(dashboard_live, "#run-status-cell-#{run.id}")

      Enum.each(newer_runs, fn newer_run ->
        refute has_element?(dashboard_live, "#run-status-cell-#{newer_run.id}")
      end)

      assert has_element?(
               dashboard_live,
               "#runs-#{run.id} a[href='/dags/#{dag.name}/dashboard?run_id=#{run.id}&pinned_run_id=#{run.id}']"
             )

      assert has_element?(
               dashboard_live,
               "[data-testid='sum_41-at-run-#{run.id}-link'][href='/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=sum_41&pinned_run_id=#{run.id}']"
             )

      assert has_element?(
               dashboard_live,
               "#next-page[href='/dags/#{dag.name}/dashboard?page=2']"
             )

      new_run = run_fixture(%{dag_id: dag.id})
      Gust.PubSub.broadcast_run_started(dag.id, new_run.id)

      refute has_element?(dashboard_live, "#run-status-cell-#{new_run.id}")

      dashboard_live
      |> element("#clear-history-pinned")
      |> render_click()

      assert_redirect dashboard_live, ~g"/dags/#{dag.name}/dashboard?page=1"
    end

    test "drops runs deleted by the pruner", %{conn: conn, dag: dag, run: run} do
      kept_run = run_fixture(%{dag_id: dag.id})
      {:ok, dashboard_live, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard")
      assert has_element?(dashboard_live, "#runs-#{run.id}")

      Gust.PubSub.broadcast_runs_pruned(dag.id, [run.id])

      refute has_element?(dashboard_live, "#runs-#{run.id}")
      assert has_element?(dashboard_live, "#runs-#{kept_run.id}")

      assert has_element?(
               dashboard_live,
               "#flash-info",
               "1 run(s) was deleted by the DAG's run retention"
             )
    end

    test "leaves a selected run deleted by the pruner", %{conn: conn, dag: dag, run: run} do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}")

      Gust.PubSub.broadcast_runs_pruned(dag.id, [run.id])

      flash = assert_redirect(dashboard_live, ~g"/dags/#{dag.name}/dashboard")
      assert flash["warning"] =~ "deleted by the DAG's run retention"
    end

    test "leaves a pinned run deleted by the pruner", %{conn: conn, dag: dag, run: run} do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?pinned_run_id=#{run.id}")

      Gust.PubSub.broadcast_runs_pruned(dag.id, [run.id])

      assert_redirect(dashboard_live, ~g"/dags/#{dag.name}/dashboard")
    end

    test "display task logs", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      log_content = "hello from log"
      log = log_fixture(%{task_id: task.id, content: log_content, level: "info", attempt: 1})

      log_debug =
        log_fixture(%{task_id: task.id, content: log_content, level: "debug", attempt: 1})

      log_warn = log_fixture(%{task_id: task.id, content: log_content, level: "warn", attempt: 1})

      log_error =
        log_fixture(%{task_id: task.id, content: log_content, level: "error", attempt: 1})

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      log_html = dashboard_live |> element("#log-list") |> render()
      assert log_html =~ log.content
      assert has_element?(dashboard_live, "#logs-#{log.id}")
      assert has_element?(dashboard_live, "#logs-#{log_debug.id}")
      assert has_element?(dashboard_live, "#logs-#{log_warn.id}")
      assert has_element?(dashboard_live, "#logs-#{log_error.id}")

      dashboard_live
      |> element("#log-filter")
      |> render_change(%{"_target" => "level", "level" => "info"})

      assert has_element?(dashboard_live, "#logs-#{log.id}")
      refute has_element?(dashboard_live, "#logs-#{log_warn.id}")

      dashboard_live
      |> element("#log-filter")
      |> render_change(%{"_target" => "level", "level" => ""})

      assert has_element?(dashboard_live, "#logs-#{log_warn.id}")
    end

    test "displays an empty logs state for a selected item with no logs", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      assert has_element?(dashboard_live, "#logs-empty-state")
      refute has_element?(dashboard_live, "#logs-empty-state svg")
      assert has_element?(dashboard_live, "#log-filter")
      assert has_element?(dashboard_live, "#log-list")

      empty_state_html = render(element(dashboard_live, "#logs-empty-state"))
      assert empty_state_html =~ "The selected item has not emitted any logs yet."
    end

    test "shows the empty logs state when filtering removes all logs", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      log = log_fixture(%{task_id: task.id, content: "info log", level: "info", attempt: 1})

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      refute has_element?(dashboard_live, "#logs-empty-state")
      assert has_element?(dashboard_live, "#logs-#{log.id}")

      dashboard_live
      |> element("#log-filter")
      |> render_change(%{"_target" => "level", "level" => "warn"})

      assert has_element?(dashboard_live, "#logs-empty-state")
      refute has_element?(dashboard_live, "#logs-#{log.id}")
    end

    test "click on non-existent task", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      empty_task_name = @other_task

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard")

      assert dashboard_live
             |> element("[data-testid='#{task.name}-at-run-#{run.id}-link']")
             |> has_element?()

      refute dashboard_live
             |> element("[data-testid='#{empty_task_name}-at-run-#{run.id}-link']")
             |> has_element?()
    end

    test "display selected run", %{
      conn: conn,
      dag: dag,
      run: run
    } do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}")

      assert dashboard_live
             |> element("#runs-#{run.id}.selected-run")
             |> has_element?()
    end

    test "display selected task", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      other_task_same_run = task_fixture(%{run_id: run.id, name: @other_task})
      other_run = run_fixture(%{dag_id: dag.id})
      other_task_other_run = task_fixture(%{run_id: other_run.id, name: @other_task})
      short_format = Application.get_env(:gust_web, :display_date_format)[:short]

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      assert dashboard_live |> element("#inserted-at") |> render() =~
               Calendar.strftime(task.inserted_at, short_format)

      assert dashboard_live |> element("#updated-at") |> render() =~
               Calendar.strftime(task.updated_at, short_format)

      assert render(element(dashboard_live, "#selected-item-title")) =~ task.name
      assert render(element(dashboard_live, "#selected-item #ID")) =~ "#{task.id}"

      assert dashboard_live
             |> element("##{task.name}-at-run-#{run.id}.selected")
             |> has_element?()

      refute dashboard_live
             |> element("##{other_task_same_run.name}-at-run-#{run.id}.selected")
             |> has_element?()

      refute dashboard_live
             |> element("##{other_task_other_run.name}-at-run-#{other_run.id}.selected")
             |> has_element?()
    end

    test "displays the task instances table when a task name has multiple map indexes", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, task} = Flows.update_task_mapping(task, 0, %{})

      mapped_task =
        task_fixture(%{
          run_id: run.id,
          name: task.name,
          map_index: 1
        })

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      assert has_element?(dashboard_live, "#mapped-task-runs")
      assert has_element?(dashboard_live, "#mapped-task-run-#{task.id}")
      assert has_element?(dashboard_live, "#mapped-task-run-#{mapped_task.id}")
    end

    test "display task result", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      result = %{"less_than_jake" => "Sleep It Off"}
      Flows.update_task_result(task, result)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      task_result_html = render(element(dashboard_live, "#task-result"))
      refute dashboard_live |> element("#task-error") |> has_element?()
      assert task_result_html =~ result |> Map.values() |> Enum.join()
      assert task_result_html =~ result |> Map.keys() |> Enum.join()
      assert has_element?(dashboard_live, "#task-result-title")
      assert has_element?(dashboard_live, "#task-result[phx-hook='JsonViewer']")
      assert has_element?(dashboard_live, "#task-result-tree[phx-update='ignore']")

      for action <- ~w(expand-all collapse-all copy) do
        assert has_element?(
                 dashboard_live,
                 "#task-result-#{action}[data-json-action='#{action}']"
               )
      end

      refute has_element?(dashboard_live, "#task-result-too-large")

      assert has_element?(
               dashboard_live,
               ~s(#task-result-open[href="#{~g"/tasks/#{task.id}/result"}"])
             )
    end

    test "uses the configured max result preview size", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      previous = Application.fetch_env(:gust_web, :max_task_result_size)
      Application.put_env(:gust_web, :max_task_result_size, 10)

      on_exit(fn ->
        case previous do
          {:ok, value} -> Application.put_env(:gust_web, :max_task_result_size, value)
          :error -> Application.delete_env(:gust_web, :max_task_result_size)
        end
      end)

      Flows.update_task_result(task, %{"less_than_jake" => "Sleep It Off"})

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      refute has_element?(dashboard_live, "#task-result")
      assert has_element?(dashboard_live, "#task-result-too-large")
    end

    test "links to a separate page instead of previewing a large result", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      Flows.update_task_result(task, %{"data" => String.duplicate("x", 150_000)})

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      refute has_element?(dashboard_live, "#task-result")
      assert has_element?(dashboard_live, "#task-result-too-large")

      assert has_element?(
               dashboard_live,
               ~s(#task-result-open-link[href="#{~g"/tasks/#{task.id}/result"}"])
             )
    end

    test "display task error", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      error_msg = "ops..."

      error = %{
        type: :id,
        value: "say_hi",
        message: error_msg
      }

      Flows.update_task_error(task, error)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      task_error_html = element(dashboard_live, "#task-error") |> render()

      assert has_element?(dashboard_live, "#task-error.alert.alert-error")
      refute has_element?(dashboard_live, "#task-error svg")
      assert task_error_html =~ to_string(error[:type])
      assert task_error_html =~ error[:value]
      assert task_error_html =~ error_msg
      refute has_element?(dashboard_live, "#task-error-stacktrace")
    end

    test "links a task error to its external reporter and refreshes the link", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      error = %{
        type: "RuntimeError",
        message: "ops...",
        external_reference: "https://errors.example.com/events/event-123"
      }

      {:ok, task} = Flows.update_task_error(task, error)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      assert has_element?(
               dashboard_live,
               "#task-error-external-link[href='https://errors.example.com/events/event-123'][target='_blank'][rel='noopener noreferrer']"
             )

      unsafe_error = %{
        "type" => "RuntimeError",
        "message" => "ops...",
        "external_reference" => "javascript:alert(1)"
      }

      {:ok, _task} = Flows.update_task_error(task, unsafe_error)
      Gust.PubSub.broadcast_task_updated(task.id)

      refute has_element?(dashboard_live, "#task-error-external-link")
    end

    test "does not display a persisted task error while the task is running", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      error = %{
        type: "RuntimeError",
        value: "running-task",
        message: "stale error"
      }

      {:ok, task} = Flows.update_task_error(task, error)
      {:ok, _task} = Flows.update_task_status(task, :running)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      refute has_element?(dashboard_live, "#task-error")

      assert has_element?(
               dashboard_live,
               "#task-status-progress[role='progressbar']"
             )

      assert has_element?(dashboard_live, "#task-status-progress .task-status-progress__bar")
    end

    test "hides a displayed task error when the task starts running", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      error = %{
        type: "RuntimeError",
        value: "starting-task",
        message: "previous attempt failed"
      }

      {:ok, task} = Flows.update_task_error(task, error)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      assert has_element?(dashboard_live, "#task-error")

      {:ok, _task} = Flows.update_task_status(task, :running)
      Gust.PubSub.broadcast_run_status(run.id, :running, task.id)

      refute has_element?(dashboard_live, "#task-error")
      assert has_element?(dashboard_live, "#task-status-progress")
    end

    test "display task error stacktrace", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      error = %{
        type: "RuntimeError",
        message: "ops...",
        stacktrace: [
          %{
            module: "FailingTask",
            function: "run",
            arity: 1,
            file: "lib/failing_task.ex",
            line: 17,
            column: 5
          }
        ]
      }

      Flows.update_task_error(task, error)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      assert has_element?(dashboard_live, "#task-error-stacktrace")

      stacktrace_html = dashboard_live |> element("#task-error-stacktrace") |> render()
      assert stacktrace_html =~ "lib/failing_task.ex:17:5"
      assert stacktrace_html =~ "FailingTask.run/1"
    end

    test "display mermaid chart", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, _run} = Gust.Flows.update_run_status(run, :running)
      {:ok, _task} = Gust.Flows.update_task_status(task, :running)
      {:ok, dashboard_live, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard")

      mermaid_html = render(element(dashboard_live, "#mermaid-chart"))
      assert mermaid_html =~ GustWeb.Mermaid.chart(@tasks) |> String.replace("-->", "--&gt;")
      refute mermaid_source(dashboard_live) =~ "\nclass "
    end

    test "keeps an unmapped task's waiting and retrying statuses", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, task} = Flows.update_task_status(task, :waiting)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}")

      assert mermaid_source(dashboard_live) =~ "class #{task.name} status-waiting"
      assert has_element?(dashboard_live, "##{task.name}-at-run-#{run.id}.status-waiting")
      refute has_element?(dashboard_live, "##{task.name}-at-run-#{run.id}.status-running")

      {:ok, _task} = Flows.update_task_status(task, :retrying)
      Gust.PubSub.broadcast_run_status(run.id, :running, task.id)

      assert mermaid_source(dashboard_live) =~ "class #{task.name} status-retrying"
      refute mermaid_source(dashboard_live) =~ "class #{task.name} status-running"
      assert has_element?(dashboard_live, "##{task.name}-at-run-#{run.id}.status-retrying")
    end

    test "matches the selected run task statuses on the mermaid graph", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, task} = Flows.update_task_status(task, :running)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}")

      assert mermaid_source(dashboard_live) =~ "class #{task.name} status-running"

      assert has_element?(
               dashboard_live,
               "##{task.name}-at-run-#{run.id}.task-grid-cell--running"
             )

      refute mermaid_source(dashboard_live) =~ "selected-task"

      {:ok, _task} = Flows.update_task_status(task, :succeeded)
      Gust.PubSub.broadcast_run_status(run.id, :running, task.id)

      assert mermaid_source(dashboard_live) =~ "class #{task.name} status-succeeded"
      refute mermaid_source(dashboard_live) =~ "class #{task.name} status-running"

      refute has_element?(
               dashboard_live,
               "##{task.name}-at-run-#{run.id}.task-grid-cell--running"
             )
    end

    test "marks the selected task on the mermaid graph", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      assert mermaid_source(dashboard_live) =~ "class #{task.name} selected-task"
    end

    test "display dag code", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, _run} = Gust.Flows.update_run_status(run, :running)
      {:ok, _task} = Gust.Flows.update_task_status(task, :running)
      {:ok, dashboard_live, html} = live(conn, ~g"/dags/#{dag.name}/dashboard")

      assert has_element?(dashboard_live, "#code-highlight")
      assert has_element?(dashboard_live, "#code-highlight.language-elixir")
      assert html =~ @code
    end

    for {extension, language} <- [
          {".yml", "yaml"},
          {".yaml", "yaml"},
          {".py", "python"},
          {".unknown", "elixir"}
        ] do
      @tag code_extension: extension
      test "highlights #{extension} DAG code as #{language}", %{conn: conn, dag: dag} do
        {:ok, dashboard_live, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard")

        assert has_element?(
                 dashboard_live,
                 "pre.language-#{unquote(language)} > #code-highlight.language-#{unquote(language)}",
                 String.trim(@code)
               )
      end
    end

    test "dag has schedule", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, _run} = Gust.Flows.update_run_status(run, :running)
      {:ok, _task} = Gust.Flows.update_task_status(task, :running)
      {:ok, _dashboard_live, html} = live(conn, ~g"/dags/#{dag.name}/dashboard")

      assert html =~ @schedule_option
    end

    test "run is updated", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, run} = Gust.Flows.update_run_status(run, :running)
      {:ok, _task} = Gust.Flows.update_task_status(task, :running)
      {:ok, dashboard_live, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard")

      assert has_element?(
               dashboard_live,
               "#run-status-cell-#{run.id}.task-grid-cell--running"
             )

      Flows.update_run_status(run, :succeeded)

      Gust.PubSub.broadcast_run_status(run.id, :succeeded)

      assert has_element?(dashboard_live, "#run-status-cell-#{run.id}.status-succeeded")

      refute has_element?(
               dashboard_live,
               "#run-status-cell-#{run.id}.task-grid-cell--running"
             )
    end

    test "batches run updates that arrive close together", %{conn: conn, dag: dag, run: run} do
      put_refresh_interval(100)
      {:ok, run} = Flows.update_run_status(run, :running)
      {:ok, dashboard_live, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard")

      Flows.update_run_status(run, :succeeded)

      for _event <- 1..20 do
        Gust.PubSub.broadcast_run_status(run.id, :running, 0)
      end

      Gust.PubSub.broadcast_run_status(run.id, :succeeded)

      assert has_element?(dashboard_live, "#run-status-cell-#{run.id}.task-grid-cell--running")

      Process.sleep(200)

      assert has_element?(dashboard_live, "#run-status-cell-#{run.id}.status-succeeded")
    end

    test "drops a queued update for a run the pruner deleted", %{conn: conn, dag: dag, run: run} do
      put_refresh_interval(100)
      {:ok, dashboard_live, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard")

      Gust.PubSub.broadcast_run_status(run.id, :running)
      {:ok, _deleted} = Flows.delete_runs_on_dag(dag.id, [run.id])
      Gust.PubSub.broadcast_runs_pruned(dag.id, [run.id])

      Process.sleep(200)

      assert Process.alive?(dashboard_live.pid)
      refute has_element?(dashboard_live, "#runs-#{run.id}")
    end

    test "selected run details are reloaded when its status changes", %{
      conn: conn,
      dag: dag,
      run: run
    } do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}")

      {:ok, _run} = Flows.update_run_status(run, :succeeded)
      Gust.PubSub.broadcast_run_status(run.id, :succeeded)

      assert render(element(dashboard_live, "[data-testid='status-badge']")) =~ "succeeded"
    end

    test "ignores task detail reload for an unrelated task", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      other_task = task_fixture(%{run_id: run.id, name: @other_task})

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      {:ok, _other_task} = Flows.update_task_status(other_task, :succeeded)

      send(
        dashboard_live.pid,
        {:dag, :run_status, %{run_id: run.id, status: :succeeded, task_id: other_task.id}}
      )

      assert render(element(dashboard_live, "[data-testid='status-badge']")) =~ "created"
    end

    test "log is created", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      log_content = "hello from log"

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      log = log_fixture(%{task_id: task.id, content: log_content, level: "info", attempt: 1})

      Gust.PubSub.broadcast_log(task.id, log.id)

      refute has_element?(dashboard_live, "#logs-empty-state")

      log_html = dashboard_live |> element("#log-list") |> render()
      assert log_html =~ log.content
    end

    test "ignores a log event for a task other than the selected task", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      other_task = task_fixture(%{run_id: run.id, name: @other_task})

      log =
        log_fixture(%{
          task_id: other_task.id,
          content: "unrelated task log",
          level: "info",
          attempt: 1
        })

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      send(
        dashboard_live.pid,
        {:task, :log, %{task_id: other_task.id, log_id: log.id}}
      )

      refute has_element?(dashboard_live, "#logs-#{log.id}")
      refute render(element(dashboard_live, "#log-list")) =~ log.content
    end

    test "dag run started", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, _run} = Gust.Flows.update_run_status(run, :running)
      {:ok, _task} = Gust.Flows.update_task_status(task, :running)
      {:ok, dashboard_live, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard")

      new_run = run_fixture(%{dag_id: dag.id})
      Gust.PubSub.broadcast_run_started(dag.id, new_run.id)

      assert dashboard_live |> has_element?("#run-status-cell-#{new_run.id}.status-created")
    end

    test "dag file is updated unsucessfully", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, _run} = Gust.Flows.update_run_status(run, :running)
      {:ok, _task} = Gust.Flows.update_task_status(task, :running)
      {:ok, dashboard_live, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard")

      error_msg = "Syntax erro!"
      error = {[], error_msg, ""}
      Gust.PubSub.broadcast_file_update(dag.name, {:error, error}, "reload")

      code_html = render(element(dashboard_live, "#compilation-error"))
      assert code_html =~ error_msg

      reload_time_html = render(element(dashboard_live, "#reload-time"))
      assert reload_time_html =~ ~r/\d{2}:\d{2}:\d{2} \d{2}\/\d{2}/
    end

    test "dag file is updated sucessfully", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task,
      dag_file: dag_file
    } do
      {:ok, _run} = Gust.Flows.update_run_status(run, :running)
      {:ok, _task} = Gust.Flows.update_task_status(task, :running)
      {:ok, dashboard_live, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard")

      updated_code = "Goodbye!"

      File.write!(dag_file, updated_code)
      new_tasks = %{new_task: %{upstream: MapSet.new(["new_tchau"])}}
      bd = System.tmp_dir!()
      File.write("#{bd}/test_new_fs.ex", updated_code)

      dag_def = %Definition{
        mod: @mock_mod,
        task_list: [task.name],
        tasks: new_tasks,
        stages: [[task.name]],
        file_path: "#{bd}/test_new_fs.ex"
      }

      Gust.PubSub.broadcast_file_update(dag.name, {:ok, dag_def}, "reload")

      mermaid_html = render(element(dashboard_live, "#mermaid-chart"))
      assert mermaid_html =~ GustWeb.Mermaid.chart(new_tasks) |> String.replace("-->", "--&gt;")

      code_html = render(element(dashboard_live, "#code-highlight"))
      assert code_html =~ updated_code

      assert has_element?(dashboard_live, "#reload-time")

      reload_time_html = render(element(dashboard_live, "#reload-time"))
      assert reload_time_html =~ ~r/\d{2}:\d{2}:\d{2} \d{2}\/\d{2}/
    end

    test "click on cancel on running", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, running_task} = Gust.Flows.update_task_status(task, :running)

      {:ok, dashboard_live, _html} =
        live(
          conn,
          ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{running_task.name}"
        )

      GustWeb.DAGTerminatorMock
      |> expect(:cancel, fn ^running_task -> {:ok, running_task} end)

      assert dashboard_live |> element("#cancel") |> render_click() =~
               "Task: #{running_task.name} was cancelled"

      refute has_element?(dashboard_live, "#cancel[disabled]")

      {:ok, _failed_task} = Gust.Flows.update_task_status(running_task, :failed)
      Gust.PubSub.broadcast_run_status(run.id, :failed, running_task.id)

      assert has_element?(dashboard_live, "#cancel[disabled]")

      assert has_element?(
               dashboard_live,
               "##{running_task.name}-at-run-#{run.id}.status-failed"
             )

      assert render(element(dashboard_live, "[data-testid='status-badge']")) =~ "failed"
    end

    test "shows an error when a running task cannot be cancelled", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, running_task} = Gust.Flows.update_task_status(task, :running)

      {:ok, dashboard_live, _html} =
        live(
          conn,
          ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{running_task.name}"
        )

      GustWeb.DAGTerminatorMock
      |> expect(:cancel, fn ^running_task -> {:error, :run_owner_unavailable} end)

      dashboard_live |> element("#cancel") |> render_click()

      assert has_element?(dashboard_live, "#flash-error .alert-error")

      assert render(element(dashboard_live, "#flash-error")) =~
               "Task: #{running_task.name} could not be cancelled: run_owner_unavailable"
    end

    test "click on all runs", %{
      conn: conn,
      dag: dag
    } do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard")

      dashboard_live |> element("#all-runs") |> render_click()

      assert_redirect dashboard_live, ~g"/dags/#{dag.name}/runs?page_size=30&page=1"
    end

    test "click on next page", %{
      conn: conn,
      dag: dag
    } do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard")

      dashboard_live |> element("#next-page") |> render_click()

      assert_redirect dashboard_live, ~g"/dags/#{dag.name}/dashboard?page=2"
    end

    test "click on prev page when page is 1", %{
      conn: conn,
      dag: dag
    } do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard")

      dashboard_live |> element("#prev-page") |> render_click()

      assert_redirect dashboard_live, ~g"/dags/#{dag.name}/dashboard?page=1"
    end

    test "click on prev page when page is pargen than 1", %{
      conn: conn,
      dag: dag
    } do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?page=2")

      dashboard_live |> element("#prev-page") |> render_click()

      assert_redirect dashboard_live, ~g"/dags/#{dag.name}/dashboard?page=1"
    end

    test "invalid page falls back to the first page", %{
      conn: conn,
      dag: dag
    } do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?page=invalid")

      assert has_element?(
               dashboard_live,
               "#next-page[href='/dags/#{dag.name}/dashboard?page=2']"
             )

      assert has_element?(
               dashboard_live,
               "#prev-page[href='/dags/#{dag.name}/dashboard?page=1']"
             )
    end

    test "unknown task selection renders without a selected item", %{
      conn: conn,
      dag: dag,
      run: run
    } do
      {:ok, dashboard_live, _html} =
        live(
          conn,
          ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=missing-task"
        )

      refute has_element?(dashboard_live, "#selected-item")
    end

    test "stale cancel event does not crash for a task that is no longer running", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      assert render_click(dashboard_live, "cancel") =~
               "Task: #{task.name} is not running"
    end

    test "selected task receives status updates when its run is outside the current page", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      for seconds <- 1..30 do
        run_fixture(%{
          dag_id: dag.id,
          inserted_at: DateTime.add(now, seconds, :second)
        })
      end

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      refute has_element?(dashboard_live, "#run-status-cell-#{run.id}")

      {:ok, _task} = Flows.update_task_status(task, :succeeded)
      Gust.PubSub.broadcast_run_status(run.id, :succeeded, task.id)

      assert render(element(dashboard_live, "[data-testid='status-badge']")) =~ "succeeded"
    end

    test "click on cancel on retrying", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, running_task} = Gust.Flows.update_task_status(task, :retrying)

      {:ok, dashboard_live, _html} =
        live(
          conn,
          ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{running_task.name}"
        )

      GustWeb.DAGTerminatorMock
      |> expect(:cancel, fn ^running_task -> {:ok, running_task} end)

      assert dashboard_live |> element("#cancel") |> render_click() =~
               "Task: #{running_task.name} was cancelled"

      refute has_element?(dashboard_live, "#cancel[disabled]")
    end

    test "click on cancel on waiting", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, waiting_task} = Gust.Flows.update_task_status(task, :waiting)

      {:ok, dashboard_live, _html} =
        live(
          conn,
          ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{waiting_task.name}"
        )

      GustWeb.DAGTerminatorMock
      |> expect(:cancel, fn ^waiting_task -> {:ok, waiting_task} end)

      assert dashboard_live |> element("#cancel") |> render_click() =~
               "Task: #{waiting_task.name} was cancelled"

      refute has_element?(dashboard_live, "#cancel[disabled]")
    end

    test "click restart run on succeeded run", %{
      conn: conn,
      dag: dag,
      run: run
    } do
      {:ok, failed_run} = Gust.Flows.update_run_status(run, :succeeded)

      GustWeb.DAGRunTriggerMock
      |> expect(:reset_run, fn %Flows.Run{id: run_id, status: :succeeded} ->
        assert run_id == failed_run.id
        run
      end)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{failed_run.id}")

      assert dashboard_live |> element("#restart") |> render_click() =~
               "Run: #{failed_run.id} was restarted"
    end

    test "does not show restart all for a single task selection", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      refute has_element?(dashboard_live, "#restart-all")
    end

    test "click restart task on succeeded task", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, succeeded_task} = Gust.Flows.update_task_status(task, :succeeded)

      GustWeb.DAGRunTriggerMock
      |> expect(:reset_task, fn _tasks, ^succeeded_task -> {:ok, succeeded_task} end)

      {:ok, dashboard_live, _html} =
        live(
          conn,
          ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{succeeded_task.name}"
        )

      assert dashboard_live |> element("#restart") |> render_click() =~
               "Task: #{succeeded_task.name} was restarted"
    end

    test "shows an error when a task cannot be restarted", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, succeeded_task} = Gust.Flows.update_task_status(task, :succeeded)

      GustWeb.DAGRunTriggerMock
      |> expect(:reset_task, fn _tasks, ^succeeded_task ->
        {:error, :run_owner_unavailable}
      end)

      {:ok, dashboard_live, _html} =
        live(
          conn,
          ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{succeeded_task.name}"
        )

      dashboard_live |> element("#restart") |> render_click()

      assert has_element?(dashboard_live, "#flash-error .alert-error")

      assert render(element(dashboard_live, "#flash-error")) =~
               "Task: #{succeeded_task.name} could not be restarted: run_owner_unavailable"
    end

    test "restart is disabled for a running task", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      assert dashboard_live |> has_element?("#restart[disabled]")
    end

    test "restart is disabled for a created run", %{
      conn: conn,
      dag: dag,
      run: run
    } do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}")

      assert dashboard_live |> has_element?("#restart[disabled]")
    end

    test "cancel is disabled for a task that is not running", %{
      conn: conn,
      dag: dag,
      run: run,
      task: task
    } do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

      assert dashboard_live |> has_element?("#cancel[disabled]")
    end

    test "click on trigger", %{
      conn: conn,
      dag: dag
    } do
      {:ok, dashboard_live, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard")
      dag_id = dag.id

      GustWeb.DAGRunTriggerMock
      |> expect(:dispatch_run, fn new_run ->
        {:ok, _run} = Flows.update_run_status(new_run, :enqueued)
        Flows.get_run!(new_run.id)
      end)

      triggered_flash = trigger_run(dashboard_live, dag.id, ~s({"brand": "ford"}))
      last_run = Flows.get_dag_with_runs!(dag_id).runs |> List.last()

      assert triggered_flash =~ "Run #{last_run.id} triggered"
      assert last_run.params == %{"brand" => "ford"}

      assert has_element?(
               dashboard_live,
               "#run-status-cell-#{last_run.id}.status-enqueued"
             )
    end

    test "triggering a run keeps pinned history pinned and shows an explanation", %{
      conn: conn,
      dag: dag,
      run: pinned_run
    } do
      {:ok, dashboard_live, _html} =
        live(
          conn,
          ~g"/dags/#{dag.name}/dashboard?run_id=#{pinned_run.id}&pinned_run_id=#{pinned_run.id}"
        )

      GustWeb.DAGRunTriggerMock
      |> expect(:dispatch_run, fn new_run ->
        {:ok, _run} = Flows.update_run_status(new_run, :enqueued)
        Flows.get_run!(new_run.id)
      end)

      trigger_run(dashboard_live, dag.id)

      triggered_run = Flows.get_dag_with_runs!(dag.id).runs |> List.last()

      assert has_element?(
               dashboard_live,
               "#flash-warning .alert.alert-warning",
               "Run #{triggered_run.id} triggered. Unpin your history to view it."
             )

      assert has_element?(dashboard_live, "#clear-history-pinned")
      assert has_element?(dashboard_live, "#run-status-cell-#{pinned_run.id}")
      refute has_element?(dashboard_live, "#run-status-cell-#{triggered_run.id}")
    end

    test "triggering a paused dag shows a warning and lists the created run", %{
      conn: conn,
      dag: dag
    } do
      {:ok, _dag} = Flows.toggle_enabled(dag)
      {:ok, dashboard_live, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard")

      GustWeb.DAGRunTriggerMock |> expect(:dispatch_run, fn new_run -> new_run end)

      trigger_run(dashboard_live, dag.id)

      triggered_run = Flows.get_dag_with_runs!(dag.id).runs |> List.last()

      assert has_element?(
               dashboard_live,
               "#flash-warning .alert.alert-warning",
               "Run #{triggered_run.id} created, but DAG #{dag.name} is paused."
             )

      refute has_element?(dashboard_live, "#flash-info")
      assert has_element?(dashboard_live, "#run-status-cell-#{triggered_run.id}.status-created")
    end

    test "triggering a paused dag with pinned history mentions both", %{
      conn: conn,
      dag: dag,
      run: pinned_run
    } do
      {:ok, _dag} = Flows.toggle_enabled(dag)

      {:ok, dashboard_live, _html} =
        live(
          conn,
          ~g"/dags/#{dag.name}/dashboard?run_id=#{pinned_run.id}&pinned_run_id=#{pinned_run.id}"
        )

      GustWeb.DAGRunTriggerMock |> expect(:dispatch_run, fn new_run -> new_run end)

      trigger_run(dashboard_live, dag.id)

      triggered_run = Flows.get_dag_with_runs!(dag.id).runs |> List.last()

      assert has_element?(dashboard_live, "#flash-warning", "DAG #{dag.name} is paused.")
      assert has_element?(dashboard_live, "#flash-warning", "Unpin your history to view it.")
      refute has_element?(dashboard_live, "#run-status-cell-#{triggered_run.id}")
    end

    test "display run params when present", %{
      conn: conn,
      dag: dag
    } do
      params = %{"brand" => "ford", "model" => "ranger"}

      run_with_params =
        run_fixture(%{dag_id: dag.id, params: params})

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run_with_params.id}")

      assert has_element?(dashboard_live, "#run-params")
      params_html = dashboard_live |> element("#run-params") |> render()
      assert params_html =~ "ford"
      assert params_html =~ "ranger"
      assert has_element?(dashboard_live, "#run-params-title")
      assert has_element?(dashboard_live, "#run-params[phx-hook='JsonViewer']")
    end

    test "hide run params section when params are empty", %{
      conn: conn,
      dag: dag,
      run: run
    } do
      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}")

      refute has_element?(dashboard_live, "#run-params")
    end
  end

  describe "get_expanded/1" do
    test "returns every mapped task instance with the same name and run" do
      dag = dag_fixture()
      run = run_fixture(%{dag_id: dag.id})
      other_run = run_fixture(%{dag_id: dag.id})
      task_name = "insert_models"

      first = %Flows.Task{} = task_fixture(%{run_id: run.id, name: task_name, map_index: 0})
      second = task_fixture(%{run_id: run.id, name: task_name, map_index: 1})
      _other_task = task_fixture(%{run_id: run.id, name: "other_task", map_index: 0})
      _other_run_task = task_fixture(%{run_id: other_run.id, name: task_name, map_index: 0})

      assert Dashboard.get_expanded(first) == [first, second]
      assert Dashboard.get_expanded(%Flows.Task{first | map_index: nil}) == []
    end
  end

  describe "mapped tasks" do
    test "fills a running mapped task's cell with its progress", %{conn: conn} do
      dag = dag_fixture(%{name: "mapped_progress_dag"})
      run = run_fixture(%{dag_id: dag.id})
      done_run = run_fixture(%{dag_id: dag.id})

      for {status, index} <- Enum.with_index([:succeeded, :failed, :running, :created]) do
        task_fixture(%{run_id: run.id, name: "mapped", status: status, map_index: index})
      end

      for {status, index} <- Enum.with_index([:succeeded, :failed]) do
        task_fixture(%{run_id: done_run.id, name: "mapped", status: status, map_index: index})
      end

      task_fixture(%{run_id: run.id, name: "plain", status: :running})

      dag_file = Path.join(System.tmp_dir!(), "mapped_progress_dag.ex")
      File.write!(dag_file, @code)
      on_exit(fn -> File.rm_rf!(dag_file) end)

      dag_def = %Definition{
        name: dag.name,
        mod: @mock_mod,
        task_list: ["mapped", "plain"],
        stages: [["mapped", "plain"]],
        tasks: %{
          "mapped" => %{
            upstream: MapSet.new([]),
            downstream: MapSet.new([]),
            map_over: :source,
            store_result: false
          },
          "plain" => %{upstream: MapSet.new([]), downstream: MapSet.new([]), store_result: false}
        },
        file_path: dag_file
      }

      expect(GustWeb.DAGLoaderMock, :get_definition, 2, fn _dag_id -> {:ok, dag_def} end)

      {:ok, dashboard_live, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard")

      assert has_element?(
               dashboard_live,
               ~s(#mapped-at-run-#{run.id}.status-running.task-grid-cell--progress[data-progress="2/4"][style="--progress: 50%"])
             )

      assert has_element?(dashboard_live, "#mapped-at-run-#{done_run.id}.status-failed")
      refute has_element?(dashboard_live, "#mapped-at-run-#{done_run.id}[data-progress]")
      assert has_element?(dashboard_live, "#plain-at-run-#{run.id}.status-running")
      refute has_element?(dashboard_live, "#plain-at-run-#{run.id}[data-progress]")
    end

    test "shows map badge and task run list instead of task result", %{conn: conn} do
      dag_name = "mapped_dashboard_dag"
      dag = dag_fixture(%{name: dag_name})
      run = run_fixture(%{dag_id: dag.id})
      task_name = "insert_models"

      task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :succeeded,
          map_index: 0,
          result: %{"hidden" => "result"}
        })

      mapped_task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :failed,
          map_index: 1,
          result: %{"model" => "b"}
        })

      mapped_log =
        log_fixture(%{task_id: mapped_task.id, content: "mapped log", level: "info", attempt: 1})

      dag_file = Path.join(System.tmp_dir!(), "mapped_dashboard_dag.ex")
      File.write!(dag_file, @code)

      dag_def = %Definition{
        name: dag_name,
        mod: @mock_mod,
        task_list: [task_name],
        stages: [[task_name]],
        tasks: %{
          task_name => %{
            upstream: MapSet.new(["say_by"]),
            downstream: MapSet.new([]),
            map_over: :say_by,
            store_result: false
          }
        },
        file_path: dag_file
      }

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 4, fn dag_id ->
        assert dag_id == dag.id
        {:ok, dag_def}
      end)

      on_exit(fn -> File.rm_rf!(dag_file) end)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}")

      assert render(element(dashboard_live, "##{task_name}-map-badge")) =~ "[]"
      assert mermaid_source(dashboard_live) =~ ~s(#{task_name}["#{task_name} []"])
      assert render(element(dashboard_live, "[data-testid='status-badge']")) =~ "failed"
      assert has_element?(dashboard_live, "#mapped-task-runs")
      assert has_element?(dashboard_live, "#mapped-task-run-#{task.id}")
      assert has_element?(dashboard_live, "#mapped-task-run-#{mapped_task.id}")
      assert has_element?(dashboard_live, "#show-mapped-task-#{task.id}")
      assert has_element?(dashboard_live, "#show-mapped-task-#{mapped_task.id}")
      refute has_element?(dashboard_live, "#task-result")
      refute has_element?(dashboard_live, "#log-list")

      {:ok, _mapped_task} = Flows.update_task_status(mapped_task, :succeeded)
      Gust.PubSub.broadcast_run_status(run.id, :succeeded, mapped_task.id)

      assert render(element(dashboard_live, "#mapped-task-run-#{mapped_task.id}")) =~
               "succeeded"

      assert render(element(dashboard_live, "[data-testid='status-badge']")) =~ "succeeded"

      {:ok, mapped_task_live, _html} =
        live(
          conn,
          ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}&task_index=1"
        )

      assert render(element(mapped_task_live, "#task-result")) =~ "model"
      assert render(element(mapped_task_live, "#task-result")) =~ "b"
      assert has_element?(mapped_task_live, "#log-list")
      assert has_element?(mapped_task_live, "#logs-#{mapped_log.id}")
      assert render(element(mapped_task_live, "#dag-run-task-index-link")) =~ "[1]"
      refute has_element?(mapped_task_live, "#mapped-task-runs")
    end

    test "renders the mapped task runs component", %{conn: conn} do
      dag_name = "mapped_status_filter_dag"
      dag = dag_fixture(%{name: dag_name})
      run = run_fixture(%{dag_id: dag.id})
      task_name = "insert_models"

      task =
        task_fixture(%{run_id: run.id, name: task_name, status: :succeeded, map_index: 0})

      dag_file = Path.join(System.tmp_dir!(), "mapped_status_filter_dag.ex")
      File.write!(dag_file, @code)

      dag_def = %Definition{
        name: dag_name,
        mod: @mock_mod,
        task_list: [task_name],
        stages: [[task_name]],
        tasks: %{
          task_name => %{
            upstream: MapSet.new([]),
            downstream: MapSet.new([]),
            map_over: :say_by,
            store_result: false
          }
        },
        file_path: dag_file
      }

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 2, fn dag_id ->
        assert dag_id == dag.id
        {:ok, dag_def}
      end)

      on_exit(fn -> File.rm_rf!(dag_file) end)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}")

      assert has_element?(dashboard_live, "#mapped-task-runs")
      assert has_element?(dashboard_live, "#mapped-task-status-filter")
      assert has_element?(dashboard_live, "#mapped-task-run-#{task.id}")
      assert has_element?(dashboard_live, "#mapped-task-selection-form")
      assert has_element?(dashboard_live, "#mapped-task-select-#{task.id}")
      assert has_element?(dashboard_live, "#restart[disabled]")
      assert has_element?(dashboard_live, "#cancel[disabled]")
    end

    test "navigates to the indexed mapped task view when Show is clicked", %{conn: conn} do
      dag_name = "mapped_show_navigation_dag"
      dag = dag_fixture(%{name: dag_name})
      run = run_fixture(%{dag_id: dag.id})
      task_name = "insert_models"

      _task =
        task_fixture(%{run_id: run.id, name: task_name, status: :succeeded, map_index: 0})

      mapped_task =
        task_fixture(%{run_id: run.id, name: task_name, status: :failed, map_index: 1})

      dag_file = Path.join(System.tmp_dir!(), "mapped_show_navigation_dag.ex")
      File.write!(dag_file, @code)

      dag_def = %Definition{
        name: dag_name,
        mod: @mock_mod,
        task_list: [task_name],
        stages: [[task_name]],
        tasks: %{
          task_name => %{
            upstream: MapSet.new([]),
            downstream: MapSet.new([]),
            map_over: :say_by,
            store_result: false
          }
        },
        file_path: dag_file
      }

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 2, fn dag_id ->
        assert dag_id == dag.id
        {:ok, dag_def}
      end)

      on_exit(fn -> File.rm_rf!(dag_file) end)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}")

      dashboard_live
      |> element("#show-mapped-task-#{mapped_task.id}")
      |> render_click()

      assert_redirect(
        dashboard_live,
        ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}&task_index=1&page=1"
      )
    end

    test "preserves the mapped task status filter across live updates", %{conn: conn} do
      dag_name = "mapped_status_filter_live_dag"
      dag = dag_fixture(%{name: dag_name})
      run = run_fixture(%{dag_id: dag.id})
      task_name = "insert_models"

      failed_task =
        task_fixture(%{run_id: run.id, name: task_name, status: :failed, map_index: 0})

      running_task =
        task_fixture(%{run_id: run.id, name: task_name, status: :running, map_index: 1})

      dag_file = Path.join(System.tmp_dir!(), "mapped_status_filter_live_dag.ex")
      File.write!(dag_file, @code)

      dag_def = %Definition{
        name: dag_name,
        mod: @mock_mod,
        task_list: [task_name],
        stages: [[task_name]],
        tasks: %{
          task_name => %{
            upstream: MapSet.new([]),
            downstream: MapSet.new([]),
            map_over: :say_by,
            store_result: false
          }
        },
        file_path: dag_file
      }

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 2, fn dag_id ->
        assert dag_id == dag.id
        {:ok, dag_def}
      end)

      on_exit(fn -> File.rm_rf!(dag_file) end)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}")

      dashboard_live
      |> element("#mapped-task-selection-form")
      |> render_change(%{"task_ids" => [to_string(failed_task.id)]})

      refute has_element?(dashboard_live, "#restart[disabled]")

      dashboard_live
      |> element("#mapped-task-status-filter")
      |> render_change(%{"_target" => "status", "status" => "failed"})

      assert has_element?(dashboard_live, "#restart[disabled]")
      assert has_element?(dashboard_live, "#mapped-task-run-#{failed_task.id}")
      refute has_element?(dashboard_live, "#mapped-task-run-#{running_task.id}")

      {:ok, _failed_task} = Flows.update_task_status(failed_task, :succeeded)
      Gust.PubSub.broadcast_run_status(run.id, :succeeded, failed_task.id)

      refute has_element?(dashboard_live, "#mapped-task-run-#{failed_task.id}")

      {:ok, _running_task} = Flows.update_task_status(running_task, :failed)
      Gust.PubSub.broadcast_run_status(run.id, :failed, running_task.id)

      assert has_element?(dashboard_live, "#mapped-task-run-#{running_task.id}")
      assert render(element(dashboard_live, "#mapped-task-run-#{running_task.id}")) =~ "failed"
    end

    test "restarts selected mapped task instances from the aggregate view", %{conn: conn} do
      dag_name = "mapped_restart_dag"
      dag = dag_fixture(%{name: dag_name})
      run = run_fixture(%{dag_id: dag.id})
      task_name = "insert_models"

      task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :succeeded,
          map_index: 0
        })

      _mapped_task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :failed,
          map_index: 1
        })

      dag_file = Path.join(System.tmp_dir!(), "mapped_restart_dag.ex")
      File.write!(dag_file, @code)

      dag_def = %Definition{
        name: dag_name,
        mod: @mock_mod,
        task_list: [task_name],
        stages: [[task_name]],
        tasks: %{
          task_name => %{
            upstream: MapSet.new([]),
            downstream: MapSet.new([]),
            map_over: :say_by,
            store_result: false
          }
        },
        file_path: dag_file
      }

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 2, fn dag_id ->
        assert dag_id == dag.id
        {:ok, dag_def}
      end)

      tasks_graph = dag_def.tasks
      task_id = task.id

      GustWeb.DAGRunTriggerMock
      |> expect(:reset_mapped_tasks, fn ^tasks_graph, [%Flows.Task{id: ^task_id} = task] ->
        {:ok, [{:ok, task}]}
      end)

      on_exit(fn -> File.rm_rf!(dag_file) end)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}")

      assert has_element?(dashboard_live, "#restart[disabled]")

      dashboard_live
      |> element("#mapped-task-selection-form")
      |> render_change(%{"task_ids" => [to_string(task.id)]})

      assert has_element?(dashboard_live, "#mapped-task-select-#{task.id}:checked")
      refute has_element?(dashboard_live, "#restart[disabled]")

      dashboard_live |> element("#restart") |> render_click()

      assert render(dashboard_live) =~ "1 tasks restarted"

      assert has_element?(dashboard_live, "#restart[disabled]")
    end

    test "restart selected is a no-op when the selection is no longer restartable", %{
      conn: conn
    } do
      dag_name = "mapped_restart_stale_dag"
      dag = dag_fixture(%{name: dag_name})
      run = run_fixture(%{dag_id: dag.id})
      task_name = "insert_models"

      task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :failed,
          map_index: 0
        })

      dag_file = Path.join(System.tmp_dir!(), "mapped_restart_stale_dag.ex")
      File.write!(dag_file, @code)

      dag_def = %Definition{
        name: dag_name,
        mod: @mock_mod,
        task_list: [task_name],
        stages: [[task_name]],
        tasks: %{
          task_name => %{
            upstream: MapSet.new([]),
            downstream: MapSet.new([]),
            map_over: :say_by,
            store_result: false
          }
        },
        file_path: dag_file
      }

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 2, fn dag_id ->
        assert dag_id == dag.id
        {:ok, dag_def}
      end)

      on_exit(fn -> File.rm_rf!(dag_file) end)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}")

      dashboard_live
      |> element("#mapped-task-selection-form")
      |> render_change(%{"task_ids" => [to_string(task.id)]})

      refute has_element?(dashboard_live, "#restart[disabled]")

      {:ok, _task} = Gust.Flows.update_task_status(task, :running)

      dashboard_live |> element("#restart") |> render_click()

      refute has_element?(dashboard_live, "#flash-info")
      refute has_element?(dashboard_live, "#flash-error")
    end

    test "shows an error when one of several selected restarts fails", %{conn: conn} do
      dag_name = "mapped_restart_partial_error_dag"
      dag = dag_fixture(%{name: dag_name})
      run = run_fixture(%{dag_id: dag.id})
      task_name = "insert_models"

      first_task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :failed,
          map_index: 0
        })

      second_task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :failed,
          map_index: 1
        })

      dag_file = Path.join(System.tmp_dir!(), "mapped_restart_partial_error_dag.ex")
      File.write!(dag_file, @code)

      dag_def = %Definition{
        name: dag_name,
        mod: @mock_mod,
        task_list: [task_name],
        stages: [[task_name]],
        tasks: %{
          task_name => %{
            upstream: MapSet.new([]),
            downstream: MapSet.new([]),
            map_over: :say_by,
            store_result: false
          }
        },
        file_path: dag_file
      }

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 2, fn dag_id ->
        assert dag_id == dag.id
        {:ok, dag_def}
      end)

      tasks_graph = dag_def.tasks
      first_id = first_task.id
      second_id = second_task.id

      GustWeb.DAGRunTriggerMock
      |> expect(:reset_mapped_tasks, fn ^tasks_graph,
                                        [
                                          %Flows.Task{id: ^first_id} = first,
                                          %Flows.Task{id: ^second_id}
                                        ] ->
        {:ok, [{:ok, first}, {:error, :task_not_restartable}]}
      end)

      on_exit(fn -> File.rm_rf!(dag_file) end)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}")

      dashboard_live
      |> element("#mapped-task-selection-form")
      |> render_change(%{
        "task_ids" => [to_string(first_task.id), to_string(second_task.id)]
      })

      dashboard_live |> element("#restart") |> render_click()

      assert render(element(dashboard_live, "#flash-error")) =~
               "1 tasks could not be restarted"
    end

    test "restarts every selected instance in one batch and reports a batch failure", %{
      conn: conn
    } do
      dag_name = "mapped_restart_batch_error_dag"
      dag = dag_fixture(%{name: dag_name})
      run = run_fixture(%{dag_id: dag.id})
      task_name = "insert_models"

      first_task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :failed,
          map_index: 0
        })

      second_task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :failed,
          map_index: 1
        })

      dag_file = Path.join(System.tmp_dir!(), "mapped_restart_batch_error_dag.ex")
      File.write!(dag_file, @code)

      dag_def = %Definition{
        name: dag_name,
        mod: @mock_mod,
        task_list: [task_name],
        stages: [[task_name]],
        tasks: %{
          task_name => %{
            upstream: MapSet.new([]),
            downstream: MapSet.new([]),
            map_over: :say_by,
            store_result: false
          }
        },
        file_path: dag_file
      }

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 2, fn dag_id ->
        assert dag_id == dag.id
        {:ok, dag_def}
      end)

      tasks_graph = dag_def.tasks
      first_id = first_task.id
      second_id = second_task.id

      GustWeb.DAGRunTriggerMock
      |> expect(:reset_mapped_tasks, fn ^tasks_graph,
                                        [%Flows.Task{id: ^first_id}, %Flows.Task{id: ^second_id}] ->
        {:error, :run_owner_unavailable}
      end)

      on_exit(fn -> File.rm_rf!(dag_file) end)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}")

      dashboard_live
      |> element("#mapped-task-selection-form")
      |> render_change(%{
        "task_ids" => [to_string(first_task.id), to_string(second_task.id)]
      })

      dashboard_live |> element("#restart") |> render_click()

      assert render(element(dashboard_live, "#flash-error")) =~
               "2 tasks could not be restarted: run_owner_unavailable"
    end

    test "restarts every mapped task instance in one call from the aggregate view", %{
      conn: conn
    } do
      dag_name = "mapped_restart_all_dag"
      dag = dag_fixture(%{name: dag_name})
      run = run_fixture(%{dag_id: dag.id})
      task_name = "insert_models"

      task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :succeeded,
          map_index: 0
        })

      mapped_task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :failed,
          map_index: 1
        })

      dag_file = Path.join(System.tmp_dir!(), "mapped_restart_all_dag.ex")
      File.write!(dag_file, @code)

      dag_def = %Definition{
        name: dag_name,
        mod: @mock_mod,
        task_list: [task_name],
        stages: [[task_name]],
        tasks: %{
          task_name => %{
            upstream: MapSet.new([]),
            downstream: MapSet.new([]),
            map_over: :say_by,
            store_result: false
          }
        },
        file_path: dag_file
      }

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 2, fn dag_id ->
        assert dag_id == dag.id
        {:ok, dag_def}
      end)

      tasks_graph = dag_def.tasks
      task_id = task.id
      mapped_task_id = mapped_task.id

      GustWeb.DAGRunTriggerMock
      |> expect(:reset_task_group, fn ^tasks_graph, tasks ->
        assert MapSet.new(Enum.map(tasks, & &1.id)) == MapSet.new([task_id, mapped_task_id])
        {:ok, []}
      end)

      on_exit(fn -> File.rm_rf!(dag_file) end)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}")

      dashboard_live |> element("#restart-all") |> render_click()

      assert render(dashboard_live) =~ "Task: #{task_name} was restarted"
    end

    test "shows an error when restarting every mapped task instance fails", %{conn: conn} do
      dag_name = "mapped_restart_all_error_dag"
      dag = dag_fixture(%{name: dag_name})
      run = run_fixture(%{dag_id: dag.id})
      task_name = "insert_models"

      _task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :failed,
          map_index: 0
        })

      _mapped_task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :failed,
          map_index: 1
        })

      dag_file = Path.join(System.tmp_dir!(), "mapped_restart_all_error_dag.ex")
      File.write!(dag_file, @code)

      dag_def = %Definition{
        name: dag_name,
        mod: @mock_mod,
        task_list: [task_name],
        stages: [[task_name]],
        tasks: %{
          task_name => %{
            upstream: MapSet.new([]),
            downstream: MapSet.new([]),
            map_over: :say_by,
            store_result: false
          }
        },
        file_path: dag_file
      }

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 2, fn dag_id ->
        assert dag_id == dag.id
        {:ok, dag_def}
      end)

      tasks_graph = dag_def.tasks

      GustWeb.DAGRunTriggerMock
      |> expect(:reset_task_group, fn ^tasks_graph, _tasks -> {:error, :run_owner_unavailable} end)

      on_exit(fn -> File.rm_rf!(dag_file) end)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}")

      dashboard_live |> element("#restart-all") |> render_click()

      assert has_element?(dashboard_live, "#flash-error .alert-error")

      assert render(element(dashboard_live, "#flash-error")) =~
               "Task: #{task_name} could not be restarted: run_owner_unavailable"
    end

    test "cancels cancellable mapped task instances from the aggregate view", %{conn: conn} do
      dag_name = "mapped_cancel_dag"
      dag = dag_fixture(%{name: dag_name})
      run = run_fixture(%{dag_id: dag.id})
      task_name = "insert_models"

      _failed_task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :failed,
          map_index: 0
        })

      running_task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :running,
          map_index: 1
        })

      dag_file = Path.join(System.tmp_dir!(), "mapped_cancel_dag.ex")
      File.write!(dag_file, @code)

      dag_def = %Definition{
        name: dag_name,
        mod: @mock_mod,
        task_list: [task_name],
        stages: [[task_name]],
        tasks: %{
          task_name => %{
            upstream: MapSet.new([]),
            downstream: MapSet.new([]),
            map_over: :say_by,
            store_result: false
          }
        },
        file_path: dag_file
      }

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 2, fn dag_id ->
        assert dag_id == dag.id
        {:ok, dag_def}
      end)

      on_exit(fn ->
        File.rm_rf!(dag_file)
      end)

      running_task_id = running_task.id

      GustWeb.DAGTerminatorMock
      |> expect(:cancel, fn %Flows.Task{id: ^running_task_id} = task -> {:ok, task} end)
      |> expect(:cancel, fn %Flows.Task{id: ^running_task_id} ->
        {:error, :run_owner_unavailable}
      end)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}")

      assert render(element(dashboard_live, "[data-testid='status-badge']")) =~ "running"
      assert has_element?(dashboard_live, "#cancel[disabled]")

      dashboard_live
      |> element("#mapped-task-selection-form")
      |> render_change(%{"task_ids" => [to_string(running_task.id)]})

      dashboard_live |> element("#cancel") |> render_click()

      assert render(dashboard_live) =~ "1 tasks canceled"

      assert has_element?(dashboard_live, "#cancel[disabled]")

      dashboard_live
      |> element("#mapped-task-selection-form")
      |> render_change(%{"task_ids" => [to_string(running_task.id)]})

      dashboard_live |> element("#cancel") |> render_click()

      assert render(dashboard_live) =~ "1 tasks could not be canceled"

      assert has_element?(dashboard_live, "#flash-error .alert-error")
    end

    test "cancel selected is a no-op when the selection is no longer cancellable", %{
      conn: conn
    } do
      dag_name = "mapped_cancel_stale_dag"
      dag = dag_fixture(%{name: dag_name})
      run = run_fixture(%{dag_id: dag.id})
      task_name = "insert_models"

      running_task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :running,
          map_index: 0
        })

      dag_file = Path.join(System.tmp_dir!(), "mapped_cancel_stale_dag.ex")
      File.write!(dag_file, @code)

      dag_def = %Definition{
        name: dag_name,
        mod: @mock_mod,
        task_list: [task_name],
        stages: [[task_name]],
        tasks: %{
          task_name => %{
            upstream: MapSet.new([]),
            downstream: MapSet.new([]),
            map_over: :say_by,
            store_result: false
          }
        },
        file_path: dag_file
      }

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 2, fn dag_id ->
        assert dag_id == dag.id
        {:ok, dag_def}
      end)

      on_exit(fn -> File.rm_rf!(dag_file) end)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}")

      dashboard_live
      |> element("#mapped-task-selection-form")
      |> render_change(%{"task_ids" => [to_string(running_task.id)]})

      refute has_element?(dashboard_live, "#cancel[disabled]")

      {:ok, _task} = Gust.Flows.update_task_status(running_task, :succeeded)

      dashboard_live |> element("#cancel") |> render_click()

      refute has_element?(dashboard_live, "#flash-info")
      refute has_element?(dashboard_live, "#flash-error")
    end

    test "uses deterministic precedence for tied mapped task statuses", %{conn: conn} do
      dag_name = "mapped_status_precedence_dag"
      dag = dag_fixture(%{name: dag_name})
      run = run_fixture(%{dag_id: dag.id})
      task_name = "insert_models"

      task_fixture(%{
        run_id: run.id,
        name: task_name,
        status: :succeeded,
        map_index: 0
      })

      task_fixture(%{
        run_id: run.id,
        name: task_name,
        status: :upstream_failed,
        map_index: 1
      })

      dag_file = Path.join(System.tmp_dir!(), "mapped_status_precedence_dag.ex")
      File.write!(dag_file, @code)

      dag_def = %Definition{
        name: dag_name,
        mod: @mock_mod,
        task_list: [task_name],
        stages: [[task_name]],
        tasks: %{
          task_name => %{
            upstream: MapSet.new([]),
            downstream: MapSet.new([]),
            map_over: :say_by,
            store_result: false
          }
        },
        file_path: dag_file
      }

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 2, fn dag_id ->
        assert dag_id == dag.id
        {:ok, dag_def}
      end)

      on_exit(fn -> File.rm_rf!(dag_file) end)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}")

      assert render(element(dashboard_live, "[data-testid='status-badge']")) =~
               "upstream_failed"

      assert mermaid_source(dashboard_live) =~
               "class #{task_name} status-upstream_failed"

      assert mermaid_source(dashboard_live) =~ "class #{task_name} selected-task"
    end

    test "uses mapped task statuses when the selected run is outside the current page", %{
      conn: conn
    } do
      dag_name = "off_page_mapped_status_dag"
      dag = dag_fixture(%{name: dag_name})
      run = run_fixture(%{dag_id: dag.id})
      task_name = "insert_models"

      task_fixture(%{
        run_id: run.id,
        name: task_name,
        status: :succeeded,
        map_index: 0
      })

      task_fixture(%{
        run_id: run.id,
        name: task_name,
        status: :failed,
        map_index: 1
      })

      now = DateTime.utc_now() |> DateTime.truncate(:second)

      for seconds <- 1..30 do
        run_fixture(%{
          dag_id: dag.id,
          inserted_at: DateTime.add(now, seconds, :second)
        })
      end

      dag_file = Path.join(System.tmp_dir!(), "off_page_mapped_status_dag.ex")
      File.write!(dag_file, @code)

      dag_def = %Definition{
        name: dag_name,
        mod: @mock_mod,
        task_list: [task_name],
        stages: [[task_name]],
        tasks: %{
          task_name => %{
            upstream: MapSet.new([]),
            downstream: MapSet.new([]),
            map_over: :say_by,
            store_result: false
          }
        },
        file_path: dag_file
      }

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 2, fn dag_id ->
        assert dag_id == dag.id
        {:ok, dag_def}
      end)

      on_exit(fn -> File.rm_rf!(dag_file) end)

      {:ok, dashboard_live, _html} =
        live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}")

      refute has_element?(dashboard_live, "#run-status-cell-#{run.id}")

      assert mermaid_source(dashboard_live) =~
               "class #{task_name} status-failed"

      assert mermaid_source(dashboard_live) =~ "class #{task_name} selected-task"
    end

    test "restarts the selected mapped task instance from the indexed view", %{conn: conn} do
      dag_name = "mapped_restart_index_dag"
      dag = dag_fixture(%{name: dag_name})
      run = run_fixture(%{dag_id: dag.id})
      task_name = "insert_models"

      _task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :succeeded,
          map_index: 0
        })

      mapped_task =
        task_fixture(%{
          run_id: run.id,
          name: task_name,
          status: :failed,
          map_index: 1
        })

      dag_file = Path.join(System.tmp_dir!(), "mapped_restart_index_dag.ex")
      File.write!(dag_file, @code)

      dag_def = %Definition{
        name: dag_name,
        mod: @mock_mod,
        task_list: [task_name],
        stages: [[task_name]],
        tasks: %{
          task_name => %{
            upstream: MapSet.new([]),
            downstream: MapSet.new([]),
            map_over: :say_by,
            store_result: false
          }
        },
        file_path: dag_file
      }

      GustWeb.DAGLoaderMock
      |> expect(:get_definition, 2, fn dag_id ->
        assert dag_id == dag.id
        {:ok, dag_def}
      end)

      tasks_graph = dag_def.tasks
      mapped_task_id = mapped_task.id

      GustWeb.DAGRunTriggerMock
      |> expect(:reset_task, fn ^tasks_graph, %Flows.Task{id: ^mapped_task_id, map_index: 1} ->
        {:ok, []}
      end)

      on_exit(fn -> File.rm_rf!(dag_file) end)

      {:ok, dashboard_live, _html} =
        live(
          conn,
          ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task_name}&task_index=1"
        )

      assert dashboard_live |> element("#restart") |> render_click() =~
               "Task: #{mapped_task.name} [1] was restarted"
    end
  end

  defp mermaid_source(view) do
    view
    |> element("#mermaid-chart")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
  end

  defp put_refresh_interval(interval) do
    previous = Application.get_env(:gust_web, :dashboard_refresh_interval)
    Application.put_env(:gust_web, :dashboard_refresh_interval, interval)
    on_exit(fn -> Application.put_env(:gust_web, :dashboard_refresh_interval, previous) end)
  end

  defp trigger_run(view, dag_id) do
    view |> element("#trigger-now-#{dag_id}") |> render_click()
    render(view)
  end

  defp trigger_run(view, dag_id, params) do
    view |> element("#trigger-with-params-#{dag_id}") |> render_click()
    view |> form("#trigger-form-#{dag_id}", trigger: %{params: params}) |> render_submit()
    render(view)
  end
end
