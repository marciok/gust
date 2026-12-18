defmodule GustWeb.DagLive.Dashboard.ActionsModalLiveTest do
  use GustWeb.ConnCase

  import Phoenix.LiveViewTest
  import Gust.FlowsFixtures
  import Mox

  alias Gust.DAG.Definition

  setup :set_mox_from_context
  setup :verify_on_exit!

  setup do
    dag = dag_fixture(%{name: "actions_dag"})
    run = run_fixture(%{dag_id: dag.id, status: :running})
    task = task_fixture(%{run_id: run.id, name: "work", status: :running})

    dag_file =
      Path.join(System.tmp_dir!(), "actions_dag_#{System.unique_integer([:positive])}.ex")

    File.write!(dag_file, "# actions dag")
    on_exit(fn -> File.rm_rf!(dag_file) end)

    dag_def = %Definition{
      name: dag.name,
      mod: MockDagMod,
      task_list: [task.name],
      stages: [[task.name]],
      tasks: %{task.name => %{upstream: MapSet.new(), downstream: MapSet.new()}},
      options: [],
      file_path: dag_file
    }

    stub(GustWeb.DAGLoaderMock, :get_definition, fn _dag_id -> {:ok, dag_def} end)

    %{dag: dag, run: run, task: task}
  end

  test "has no actions modal when nothing is selected", %{conn: conn, dag: dag} do
    {:ok, view, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard")

    refute has_element?(view, "#actions")
    refute has_element?(view, "#actions-modal")
  end

  test "the actions button opens the modal", %{conn: conn} = ctx do
    view = open_task(conn, ctx)

    assert view |> element("#actions") |> render() =~ "modal-open"
    refute has_element?(view, "#actions-modal.modal-open")
  end

  test "holds the task actions and the health check", %{conn: conn} = ctx do
    view = open_task(conn, ctx)

    for id <- ~w(restart cancel) do
      assert has_element?(view, "#actions-run-control ##{id}")
    end

    assert has_element?(view, "#actions-diagnostics #health-check")
    refute has_element?(view, "#selected-item #health-check")
  end

  test "every button closes the modal", %{conn: conn} = ctx do
    view = open_task(conn, ctx)

    for selector <- ~w(#actions-close #restart #cancel #health-check .modal-backdrop) do
      assert view |> element("#actions-modal #{selector}") |> render() =~ "remove_class",
             selector
    end
  end

  test "the health check opens its modal", %{conn: conn} = ctx do
    view = open_task(conn, ctx)

    view |> element("#health-check") |> render_click()
    render_async(view)

    assert has_element?(view, "#health-modal")
  end

  test "a run has the health check", %{conn: conn, dag: dag, run: run} do
    {:ok, view, _html} = live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}")

    assert has_element?(view, "#actions-diagnostics #health-check")
  end

  test "a mapped group has no diagnostics", %{conn: conn, run: run, task: task} = ctx do
    {:ok, _first} = Gust.Flows.update_task_mapping(task, 0, %{})
    task_fixture(%{run_id: run.id, name: task.name, status: :running, map_index: 1})

    view = open_task(conn, ctx)

    assert has_element?(view, "#actions-run-control #restart-all")
    refute has_element?(view, "#actions-diagnostics")
  end

  defp open_task(conn, %{dag: dag, run: run, task: task}) do
    {:ok, view, _html} =
      live(conn, ~g"/dags/#{dag.name}/dashboard?run_id=#{run.id}&task_name=#{task.name}")

    view
  end
end
