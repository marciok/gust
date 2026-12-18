defmodule GustWeb.DagLive.Dashboard.LogPagingLiveTest do
  use GustWeb.ConnCase

  import Gust.FlowsFixtures
  import Mox
  import Phoenix.LiveViewTest

  alias Gust.DAG.Definition

  @task_name "log_task"

  setup do
    previous = Application.fetch_env(:gust_web, :log_page_size)
    Application.put_env(:gust_web, :log_page_size, 2)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:gust_web, :log_page_size, value)
        :error -> Application.delete_env(:gust_web, :log_page_size)
      end
    end)

    dag = dag_fixture(%{name: "log_paging_dag"})
    run = run_fixture(%{dag_id: dag.id})
    task = task_fixture(%{run_id: run.id, name: @task_name})

    dag_file = Path.join(System.tmp_dir!(), "log_paging_dag.ex")
    File.write!(dag_file, "# Hello World!")
    on_exit(fn -> File.rm_rf!(dag_file) end)

    dag_def = %Definition{
      name: dag.name,
      mod: MockDagMod,
      task_list: [@task_name],
      stages: [[@task_name]],
      tasks: %{@task_name => %{upstream: MapSet.new([]), downstream: MapSet.new([])}},
      file_path: dag_file
    }

    stub(GustWeb.DAGLoaderMock, :get_definition, fn _dag_id -> {:ok, dag_def} end)

    %{dag: dag, run: run, task: task}
  end

  test "lists every log without a pager within a page", %{conn: conn} = context do
    [first, second] = create_logs(context, ["info", "info"])
    view = open_dashboard(conn, context)

    assert has_log?(view, first)
    assert has_log?(view, second)
    refute has_element?(view, "#log-pagination")
    assert has_element?(view, "#logs-header .hero-document-text")
    assert has_element?(view, "#logs-header #log-filter")
    assert has_element?(view, "#selected-item .dag-card__meta")
    refute has_element?(view, "#mapped-tasks-header")
  end

  test "opens on the latest page and shows the page size", %{conn: conn} = context do
    [first, second, third] = create_logs(context, ["info", "info", "info"])
    view = open_dashboard(conn, context)

    assert has_log?(view, third)
    refute has_log?(view, first)
    refute has_log?(view, second)
    assert has_element?(view, "#log-page-2[aria-current='page']")
    assert view |> element("#log-pagination-page-size") |> render() =~ "2 per page"
    assert view |> element("#log-count") |> render() =~ "3"
  end

  test "moves to a requested page", %{conn: conn} = context do
    [first, second, third] = create_logs(context, ["info", "info", "info"])
    view = open_dashboard(conn, context)

    view |> element("#log-page-1") |> render_click()

    assert has_log?(view, first)
    assert has_log?(view, second)
    refute has_log?(view, third)
    assert has_element?(view, "#log-page-1[aria-current='page']")
  end

  test "pages only the logs matching the level filter", %{conn: conn} = context do
    [first, second, third] = create_logs(context, ["info", "warn", "info"])
    view = open_dashboard(conn, context)

    view |> element("#log-filter") |> render_change(%{"level" => "info"})

    assert has_log?(view, first)
    refute has_log?(view, second)
    assert has_log?(view, third)
    refute has_element?(view, "#log-pagination")
    assert view |> element("#log-count") |> render() =~ "2"
  end

  test "follows live logs on the latest page", %{conn: conn} = context do
    [_first, _second, third] = create_logs(context, ["info", "info", "info"])
    view = open_dashboard(conn, context)

    [fourth] = create_logs(context, ["info"])
    send_log(view, context, fourth)

    assert has_log?(view, third)
    assert has_log?(view, fourth)
    assert view |> element("#log-count") |> render() =~ "4"

    [fifth] = create_logs(context, ["info"])
    send_log(view, context, fifth)

    assert has_log?(view, fifth)
    refute has_log?(view, third)
    assert has_element?(view, "#log-page-3[aria-current='page']")
  end

  test "does not count again a live log the page already loaded", %{conn: conn} = context do
    [first, second] = create_logs(context, ["info", "info"])
    view = open_dashboard(conn, context)

    send_log(view, context, second)

    assert has_log?(view, first)
    assert has_log?(view, second)
    refute has_element?(view, "#log-pagination")
    assert view |> element("#log-count") |> render() =~ "2"

    [third] = create_logs(context, ["info"])
    send_log(view, context, third)
    send_log(view, context, third)

    assert has_element?(view, "#log-page-2[aria-current='page']")
    assert view |> element("#log-count") |> render() =~ "3"
  end

  test "keeps an older page still when a live log arrives", %{conn: conn} = context do
    [first, _second, _third] = create_logs(context, ["info", "info", "info"])
    view = open_dashboard(conn, context)
    view |> element("#log-page-1") |> render_click()

    [fourth] = create_logs(context, ["info"])
    send_log(view, context, fourth)

    assert has_log?(view, first)
    refute has_log?(view, fourth)
    assert has_element?(view, "#log-page-1[aria-current='page']")
  end

  test "ignores a live log outside the level filter", %{conn: conn} = context do
    [first] = create_logs(context, ["warn"])
    view = open_dashboard(conn, context)
    view |> element("#log-filter") |> render_change(%{"level" => "warn"})

    [info] = create_logs(context, ["info"])
    send_log(view, context, info)

    assert has_log?(view, first)
    refute has_log?(view, info)
    assert view |> element("#log-count") |> render() =~ "1"
  end

  test "shows the log count only for a task", %{conn: conn, dag: dag, run: run} do
    {:ok, view, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}")

    refute has_element?(view, "#log-count")
  end

  defp create_logs(%{task: task}, levels) do
    for level <- levels do
      log_fixture(%{task_id: task.id, content: "#{level} log", level: level, attempt: 1})
    end
  end

  defp send_log(view, %{task: task}, log) do
    send(view.pid, {:task, :log, %{task_id: task.id, log_id: log.id}})
    render(view)
  end

  defp has_log?(view, log), do: has_element?(view, "#logs-#{log.id}")

  defp open_dashboard(conn, %{dag: dag, run: run}) do
    {:ok, view, _html} =
      live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{@task_name}")

    view
  end
end
