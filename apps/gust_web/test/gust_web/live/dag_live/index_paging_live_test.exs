defmodule GustWeb.DagLive.IndexPagingLiveTest do
  use GustWeb.ConnCase

  import Gust.FlowsFixtures
  import Mox
  import Phoenix.LiveViewTest

  alias Gust.DAG.Definition

  setup :verify_on_exit!

  setup do
    previous = Application.fetch_env(:gust_web, :dag_page_size)
    Application.put_env(:gust_web, :dag_page_size, 2)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:gust_web, :dag_page_size, value)
        :error -> Application.delete_env(:gust_web, :dag_page_size)
      end
    end)

    [gamma, alpha, beta] =
      for name <- ~w(gamma_dag alpha_dag beta_dag), do: dag_fixture(%{name: name})

    broken = dag_fixture(%{name: "broken_alpha"})

    dag_defs =
      Map.new([gamma, alpha, beta], &{&1.id, {:ok, %Definition{name: &1.name}}})
      |> Map.put(broken.id, {:error, {}})

    stub(GustWeb.DAGLoaderMock, :get_definitions, fn -> dag_defs end)

    %{alpha: alpha, beta: beta, gamma: gamma, broken: broken}
  end

  test "pages DAGs sorted by name", %{conn: conn} = context do
    {:ok, view, _html} = live(conn, ~g"/dags")

    assert listed?(view, context.alpha)
    assert listed?(view, context.beta)
    refute listed?(view, context.gamma)
    assert has_element?(view, "#dags-page-1[aria-current='page']")
    assert view |> element("#dags-pagination-page-size") |> render() =~ "2 per page"
    assert view |> element("#dag-count") |> render() =~ "3"

    view |> element("#dags-page-2") |> render_click()

    assert_patch(view, ~g"/dags?page=2")
    assert listed?(view, context.gamma)
    refute listed?(view, context.alpha)
  end

  test "shows the last page for a page past the end", %{conn: conn} = context do
    {:ok, view, _html} = live(conn, ~g"/dags?page=9")

    assert listed?(view, context.gamma)
    assert has_element?(view, "#dags-page-2[aria-current='page']")
  end

  test "searches by name, ignoring case, from the first page", %{conn: conn} = context do
    {:ok, view, _html} = live(conn, ~g"/dags?page=2")

    view |> form("#dag-filter-form", filters: %{search: " BETA "}) |> render_change()

    assert_patch(view, ~g"/dags?search=BETA")
    assert listed?(view, context.beta)
    refute listed?(view, context.alpha)
    refute has_element?(view, "#dags-pagination")
    assert view |> element("#dag-count") |> render() =~ "1"
    refute has_element?(view, "#broken-dags > div")
  end

  test "keeps the search from the URL and applies it to broken DAGs",
       %{conn: conn} = context do
    {:ok, view, _html} = live(conn, ~g"/dags?search=alpha")

    assert has_element?(view, "#dag-search[value='alpha']")
    assert listed?(view, context.alpha)
    refute listed?(view, context.beta)
    assert has_element?(view, "#broken-dags > div", context.broken.name)
  end

  test "pages only DAGs with recent failures", %{conn: conn} = context do
    for dag <- [context.alpha, context.gamma], do: run_fixture(%{dag_id: dag.id, status: :failed})

    {:ok, view, _html} = live(conn, ~g"/dags?failed_runs_only=true")

    assert listed?(view, context.alpha)
    assert listed?(view, context.gamma)
    refute listed?(view, context.beta)
    assert has_element?(view, "#recent-failures-only:checked")
    assert view |> element("#dag-count") |> render() =~ "2"
  end

  test "explains an empty result for each filter", %{conn: conn} do
    for {query, message} <- [
          {"search=nope", ~s(No DAGs match "nope".)},
          {"failed_runs_only=true", "No DAGs have failures among their ten most recent runs."},
          {"search=nope&failed_runs_only=true",
           ~s(No DAGs matching "nope" have failures among their ten most recent runs.)}
        ] do
      {:ok, view, _html} = live(conn, ~g"/dags?" <> query)

      assert view |> element("#dags-empty") |> render() =~
               Phoenix.HTML.html_escape(message) |> Phoenix.HTML.safe_to_string()
    end
  end

  defp listed?(view, dag), do: has_element?(view, "#dag-run-history-#{dag.id}")
end
