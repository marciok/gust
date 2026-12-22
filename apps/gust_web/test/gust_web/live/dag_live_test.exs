defmodule GustWeb.DagLiveTest do
  alias Gust.Flows
  use GustWeb.ConnCase

  import Phoenix.LiveViewTest
  import Gust.FlowsFixtures
  import Mox

  setup :verify_on_exit!

  describe "Index" do
    setup %{conn: conn} do
      dag = dag_fixture()
      successful_dag = dag_fixture(%{name: "successful_dag"})
      broken_dag = dag_fixture(%{name: "broken_dag"})

      dag_def = %Gust.DAG.Definition{name: dag.name}
      successful_dag_def = %Gust.DAG.Definition{name: successful_dag.name}

      dag_defs = %{
        dag.id => {:ok, dag_def},
        successful_dag.id => {:ok, successful_dag_def},
        broken_dag.id => {:error, {}}
      }

      stub(GustWeb.DAGLoaderMock, :get_definitions, fn -> dag_defs end)

      %{
        conn: conn,
        dag: dag,
        dag_def: dag_def,
        dag_defs: dag_defs,
        successful_dag: successful_dag,
        broken_dag: broken_dag
      }
    end

    test "lists all valid dags on dag folder", %{conn: conn, dag: dag, broken_dag: broken_dag} do
      {:ok, index_live, html} = live(conn, ~g"/dags")

      assert html =~ "DAGs Listing"
      assert html =~ dag.name
      assert html =~ broken_dag.name
      assert has_element?(index_live, "#mobile-navigation-button[aria-controls='app-sidebar']")
      assert has_element?(index_live, "#mobile-navigation-backdrop")

      assert has_element?(index_live, "#primary-navigation #nav-dags")
      assert has_element?(index_live, "#primary-navigation #nav-secrets")
      assert has_element?(index_live, "#primary-navigation #nav-system")
      assert has_element?(index_live, "#app-content.min-w-0.max-w-full")
      assert has_element?(index_live, "#dag-index-header [data-slot='header-actions'].w-full")
    end

    test "shows the statuses of the ten most recent runs", %{conn: conn, dag: dag} do
      runs =
        for index <- 1..12 do
          status = if rem(index, 2) == 0, do: :succeeded, else: :failed

          run_fixture(%{
            dag_id: dag.id,
            status: status,
            inserted_at: NaiveDateTime.add(~N[2024-01-01 00:00:00], index, :day)
          })
        end

      {:ok, index_live, _html} = live(conn, ~g"/dags")

      assert has_element?(index_live, "#dag-run-history-#{dag.id}")

      runs
      |> Enum.drop(2)
      |> Enum.each(fn run ->
        assert has_element?(index_live, "#dag-#{dag.id}-run-#{run.id}.status-#{run.status}")
      end)

      runs
      |> Enum.take(2)
      |> Enum.each(fn run ->
        refute has_element?(index_live, "#dag-#{dag.id}-run-#{run.id}")
      end)
    end

    test "filters dags to those with a failed recent run", %{
      conn: conn,
      dag: dag,
      dag_defs: dag_defs,
      successful_dag: successful_dag
    } do
      _failed_run = run_fixture(%{dag_id: dag.id, status: :failed})
      _successful_run = run_fixture(%{dag_id: successful_dag.id, status: :succeeded})

      {:ok, index_live, _html} = live(conn, ~g"/dags")

      assert has_element?(index_live, "#dag-index-header")

      assert has_element?(
               index_live,
               "#dag-index-header [data-slot='header-actions'] #dag-filter-form"
             )

      assert has_element?(index_live, "#recent-failures-only:not(:checked)")
      assert has_element?(index_live, "#dag-run-history-#{dag.id}")
      assert has_element?(index_live, "#dag-run-history-#{successful_dag.id}")

      index_live
      |> form("#dag-filter-form", filters: %{failed_runs_only: "true"})
      |> render_change()

      assert has_element?(index_live, "#recent-failures-only:checked")
      assert has_element?(index_live, "#dag-run-history-#{dag.id}")
      refute has_element?(index_live, "#dag-run-history-#{successful_dag.id}")

      index_live
      |> form("#dag-filter-form", filters: %{failed_runs_only: "false"})
      |> render_change()

      assert has_element?(index_live, "#recent-failures-only:not(:checked)")
      assert has_element?(index_live, "#dag-run-history-#{dag.id}")
      assert has_element?(index_live, "#dag-run-history-#{successful_dag.id}")
    end

    test "shows a reloaded dag with failed recent runs when the filter is active", %{
      conn: conn,
      broken_dag: broken_dag,
      dag_defs: dag_defs
    } do
      failed_run = run_fixture(%{dag_id: broken_dag.id, status: :failed})
      {:ok, index_live, _html} = live(conn, ~g"/dags")

      index_live
      |> form("#dag-filter-form", filters: %{failed_runs_only: "true"})
      |> render_change()

      assert has_element?(index_live, "#broken-dags > div")
      refute has_element?(index_live, "#dag-run-history-#{broken_dag.id}")

      dag_defs =
        Map.put(dag_defs, broken_dag.id, {:ok, %Gust.DAG.Definition{name: broken_dag.name}})

      stub(GustWeb.DAGLoaderMock, :get_definitions, fn -> dag_defs end)

      send(
        index_live.pid,
        {:dag, :file_updated,
         %{
           action: "reload",
           parse_result: {:ok, %Gust.DAG.Definition{name: broken_dag.name}}
         }}
      )

      assert has_element?(index_live, "#dag-run-history-#{broken_dag.id}")
      assert has_element?(index_live, "#dag-#{broken_dag.id}-run-#{failed_run.id}.status-failed")
      refute has_element?(index_live, "#broken-dags > div")
    end

    test "keeps a reloaded dag hidden when it has no failed recent runs", %{
      conn: conn,
      dag: dag,
      dag_defs: dag_defs,
      successful_dag: successful_dag
    } do
      _failed_run = run_fixture(%{dag_id: dag.id, status: :failed})
      _successful_run = run_fixture(%{dag_id: successful_dag.id, status: :succeeded})
      {:ok, index_live, _html} = live(conn, ~g"/dags")

      index_live
      |> form("#dag-filter-form", filters: %{failed_runs_only: "true"})
      |> render_change()

      assert has_element?(index_live, "#dag-run-history-#{dag.id}")
      refute has_element?(index_live, "#dag-run-history-#{successful_dag.id}")

      send(
        index_live.pid,
        {:dag, :file_updated,
         %{
           action: "reload",
           parse_result: {:ok, %Gust.DAG.Definition{name: successful_dag.name}}
         }}
      )

      refute has_element?(index_live, "#dag-run-history-#{successful_dag.id}")
    end

    test "dag file was reloaded", %{
      conn: conn,
      dag: dag,
      broken_dag: broken_dag,
      dag_defs: dag_defs
    } do
      {:ok, index_live, _html} = live(conn, ~g"/dags")
      dag_name = dag.name

      dag_def = %Gust.DAG.Definition{name: broken_dag.name}
      dag_defs = Map.put(dag_defs, broken_dag.id, {:ok, dag_def})
      stub(GustWeb.DAGLoaderMock, :get_definitions, fn -> dag_defs end)

      send(
        index_live.pid,
        {:dag, :file_updated, %{action: "reload", parse_result: {:ok, dag_def}}}
      )

      broken_dag_html = index_live |> element("#broken-dags") |> render()
      assert render(index_live) =~ dag_name
      refute broken_dag_html =~ broken_dag.name
    end

    test "file reload event when parse errored", %{conn: conn, dag: dag, dag_defs: dag_defs} do
      {:ok, index_live, _html} = live(conn, ~g"/dags")

      dag_name = dag.name
      dag_defs = Map.put(dag_defs, dag.id, {:error, {}})
      stub(GustWeb.DAGLoaderMock, :get_definitions, fn -> dag_defs end)

      send(
        index_live.pid,
        {:dag, :file_updated, %{action: "reload", dag_name: dag_name, parse_result: {:error, {}}}}
      )

      broken_dag_html = index_live |> element("#broken-dags") |> render()
      dag_html = index_live |> element("#dags") |> render()

      assert broken_dag_html =~ dag.name
      refute dag_html =~ dag.name
    end

    test "file deletion event when a dag exists", %{conn: conn, dag: dag, dag_defs: dag_defs} do
      {:ok, index_live, _html} = live(conn, ~g"/dags")

      dag_name = dag.name
      Flows.delete_dag!(dag)
      dag_defs = Map.delete(dag_defs, dag.id)
      stub(GustWeb.DAGLoaderMock, :get_definitions, fn -> dag_defs end)

      send(
        index_live.pid,
        {:dag, :file_updated,
         %{action: "removed", dag_name: dag_name, parse_result: {:error, nil}}}
      )

      refute render(index_live) =~ dag.name
    end

    test "navigate to runs afger click into a dag", %{conn: conn, dag: dag} do
      {:ok, index_live, _html} = live(conn, ~g"/dags")

      assert has_element?(index_live, ~s{[href="/dags/#{dag.name}/dashboard"]})
    end

    test "click on dag run trigger", %{conn: conn, dag: dag} do
      dag_id = dag.id
      {:ok, index_live, _html} = live(conn, ~g"/dags")

      GustWeb.DAGRunTriggerMock |> expect(:dispatch_run, fn new_run -> new_run end)

      assert has_element?(index_live, "#trigger-menu-#{dag.id} #trigger-now-#{dag.id}")
      assert has_element?(index_live, "#trigger-menu-#{dag.id} #trigger-with-params-#{dag.id}")

      triggered_flash = trigger_run(index_live, dag.id)

      last_run = Flows.get_dag_with_runs!(dag_id).runs |> List.last()

      assert triggered_flash =~ "Run #{last_run.id} triggered"
      assert last_run.params == %{}
      refute has_element?(index_live, "#trigger-modal-#{dag.id}.modal-open")
    end

    test "triggers a run with the params given in the modal", %{conn: conn, dag: dag} do
      {:ok, index_live, _html} = live(conn, ~g"/dags")

      GustWeb.DAGRunTriggerMock |> expect(:dispatch_run, fn new_run -> new_run end)

      refute has_element?(index_live, "#trigger-form-#{dag.id}")

      trigger_run(index_live, dag.id, ~s({"order_id": 42, "dry_run": true}))

      last_run = Flows.get_dag_with_runs!(dag.id).runs |> List.last()

      assert last_run.params == %{"order_id" => 42, "dry_run" => true}
      refute has_element?(index_live, "#trigger-form-#{dag.id}")
    end

    test "empty params in the modal trigger a run without params", %{conn: conn, dag: dag} do
      {:ok, index_live, _html} = live(conn, ~g"/dags")

      GustWeb.DAGRunTriggerMock |> expect(:dispatch_run, fn new_run -> new_run end)

      trigger_run(index_live, dag.id, "  \n ")

      last_run = Flows.get_dag_with_runs!(dag.id).runs |> List.last()

      assert last_run.params == %{}
      refute has_element?(index_live, "#trigger-modal-#{dag.id}.modal-open")
    end

    test "rejects params that are not a JSON object", %{conn: conn, dag: dag} do
      {:ok, index_live, _html} = live(conn, ~g"/dags")
      runs_before = length(Flows.get_dag_with_runs!(dag.id).runs)

      index_live |> element("#trigger-with-params-#{dag.id}") |> render_click()

      assert index_live
             |> form("#trigger-form-#{dag.id}", trigger: %{params: "{not json"})
             |> render_change() =~ "is not valid JSON"

      assert index_live
             |> form("#trigger-form-#{dag.id}", trigger: %{params: "[1, 2]"})
             |> render_submit() =~ "must be a JSON object"

      assert has_element?(index_live, "#trigger-form-#{dag.id}")
      assert length(Flows.get_dag_with_runs!(dag.id).runs) == runs_before
    end

    test "closing the trigger modal does not trigger a run", %{conn: conn, dag: dag} do
      {:ok, index_live, _html} = live(conn, ~g"/dags")
      runs_before = length(Flows.get_dag_with_runs!(dag.id).runs)

      index_live |> element("#trigger-with-params-#{dag.id}") |> render_click()
      assert has_element?(index_live, "#trigger-modal-#{dag.id}.modal-open")

      index_live |> element("#trigger-cancel-#{dag.id}") |> render_click()

      refute has_element?(index_live, "#trigger-modal-#{dag.id}.modal-open")
      assert length(Flows.get_dag_with_runs!(dag.id).runs) == runs_before
    end

    test "triggering a paused dag shows a warning", %{conn: conn, dag: dag} do
      {:ok, _dag} = Flows.toggle_enabled(dag)
      {:ok, index_live, _html} = live(conn, ~g"/dags")

      GustWeb.DAGRunTriggerMock |> expect(:dispatch_run, fn new_run -> new_run end)

      trigger_run(index_live, dag.id)

      last_run = Flows.get_dag_with_runs!(dag.id).runs |> List.last()

      assert has_element?(
               index_live,
               "#flash-warning .alert.alert-warning",
               "Run #{last_run.id} created, but DAG #{dag.name} is paused."
             )

      refute has_element?(index_live, "#flash-info")
    end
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
