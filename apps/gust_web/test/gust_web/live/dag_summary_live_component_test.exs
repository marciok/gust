defmodule GustWeb.DagSummaryLiveComponentTest do
  use GustWeb.ConnCase
  import Phoenix.LiveViewTest
  import Gust.FlowsFixtures
  alias Gust.Flows

  require GustWeb.LiveComponentTest
  import GustWeb.LiveComponentTest
  import Mox

  setup :verify_on_exit!

  setup do
    dag = dag_fixture(%{name: "my_dag"})
    Gust.Flows.get_dag!(dag.id)

    dag_def = %Gust.DAG.Definition{
      name: "my_dag",
      options: [schedule: "* * * *"]
    }

    %{dag: dag, dag_def: dag_def}
  end

  describe "when dag_define has error" do
    test "cannot be triggered", %{conn: conn, dag: dag, dag_def: dag_def} do
      error_description = "Ops, something went kaboom"
      message = "check your code!"

      dag_def = %{
        dag_def
        | messages: [%{message: message}],
          error: %CompileError{description: error_description}
      }

      {:ok, dag_summary, html} =
        live_component_isolated(conn, GustWeb.DagSummaryComponent, %{
          id: dag.id,
          dag: dag,
          dag_def: dag_def
        })

      assert dag_summary |> has_element?("#trigger-dag-run-#{dag.id}:disabled")

      assert html =~ error_description
      assert html =~ message
    end
  end

  test "shows errors that are not compile errors", %{conn: conn, dag: dag, dag_def: dag_def} do
    dag_def = %{dag_def | error: %RuntimeError{message: "boom at load"}}

    {:ok, dag_summary, _html} =
      live_component_isolated(conn, GustWeb.DagSummaryComponent, %{
        id: dag.id,
        dag: dag,
        dag_def: dag_def
      })

    assert dag_summary |> element("#dag-error-#{dag.id}") |> render() =~ "boom at load"
    assert has_element?(dag_summary, "#trigger-dag-run-#{dag.id}:disabled")
  end

  test "re-enabled dag", %{conn: conn, dag: dag, dag_def: dag_def} do
    dag_id = dag.id
    {:ok, dag} = Flows.toggle_enabled(dag)

    GustWeb.DAGRunTriggerMock |> expect(:dispatch_all_runs, fn ^dag_id -> nil end)

    {:ok, dag_summary, _html} =
      live_component_isolated(conn, GustWeb.DagSummaryComponent, %{
        id: dag_id,
        dag: dag,
        dag_def: dag_def
      })

    dag_summary |> element("[name='dag-enabling-toggle-#{dag.id}']") |> render_click()

    assert Gust.Flows.get_dag!(dag.id).enabled == true
  end

  test "toggle dag enabled", %{conn: conn, dag: dag, dag_def: dag_def} do
    dag_id = dag.id

    {:ok, dag_summary, _html} =
      live_component_isolated(conn, GustWeb.DagSummaryComponent, %{
        id: dag_id,
        dag: dag,
        dag_def: dag_def
      })

    dag_summary |> element("[name='dag-enabling-toggle-#{dag.id}']:checked") |> render_click()

    assert Gust.Flows.get_dag!(dag.id).enabled == false
  end

  test "link to dag runs", %{conn: conn, dag: dag, dag_def: dag_def} do
    {:ok, dag_summary, _html} =
      live_component_isolated(conn, GustWeb.DagSummaryComponent, %{
        dag: dag,
        dag_def: dag_def
      })

    assert dag_summary |> has_element?(~s{[href="/dags/#{dag.name}/dashboard"]})
    dag_summary |> element(~s{[href="/dags/#{dag.name}/dashboard"]}) |> render_click()

    assert_redirect dag_summary, "/dags/#{dag.name}/dashboard"
  end

  describe "options" do
    test "hides the options section when no option is set", %{
      conn: conn,
      dag: dag,
      dag_def: dag_def
    } do
      {:ok, dag_summary, _html} =
        live_component_isolated(conn, GustWeb.DagSummaryComponent, %{
          id: dag.id,
          dag: dag,
          dag_def: %{dag_def | options: []}
        })

      refute has_element?(dag_summary, ".dag-card__meta")
    end

    test "shows only the options the dag sets", %{conn: conn, dag: dag, dag_def: dag_def} do
      {:ok, dag_summary, _html} =
        live_component_isolated(conn, GustWeb.DagSummaryComponent, %{
          id: dag.id,
          dag: dag,
          dag_def: %{dag_def | options: [on_finished_callback: :notify]}
        })

      assert dag_summary |> element("#dag-callback-#{dag.id}") |> render() =~ "notify"

      for key <- ~w(schedule retention concurrency) do
        refute has_element?(dag_summary, "#dag-#{key}-#{dag.id}")
      end
    end

    test "shows every option the dag sets", %{conn: conn, dag: dag, dag_def: dag_def} do
      options = [
        schedule: "* * * * *",
        on_finished_callback: :notify,
        runs: [retention: [max_count: 5000], concurrency: :sequential]
      ]

      {:ok, dag_summary, _html} =
        live_component_isolated(conn, GustWeb.DagSummaryComponent, %{
          id: dag.id,
          dag: dag,
          dag_def: %{dag_def | options: options}
        })

      for {key, value} <- [
            {"schedule", "Every minute"},
            {"callback", "notify"},
            {"retention", "max_count: 5000"},
            {"concurrency", "sequential"}
          ] do
        assert dag_summary |> element("#dag-#{key}-#{dag.id}") |> render() =~ value
      end
    end

    test "shows the retention age and statuses", %{conn: conn, dag: dag, dag_def: dag_def} do
      options = [runs: [retention: [max_age: "20.days", status: :succeeded]]]

      {:ok, dag_summary, _html} =
        live_component_isolated(conn, GustWeb.DagSummaryComponent, %{
          id: dag.id,
          dag: dag,
          dag_def: %{dag_def | options: options}
        })

      assert dag_summary |> element("#dag-retention-#{dag.id}") |> render() =~
               "max_age: 20.days, status: succeeded"
    end

    test "describes the schedule with its expression and next run", %{
      conn: conn,
      dag: dag,
      dag_def: dag_def
    } do
      {:ok, dag_summary, _html} =
        live_component_isolated(conn, GustWeb.DagSummaryComponent, %{
          id: dag.id,
          dag: dag,
          dag_def: %{dag_def | options: [schedule: "@daily"]}
        })

      assert dag_summary |> element("#dag-schedule-#{dag.id}") |> render() =~ "Every day at 00:00"

      hint = dag_summary |> element("#dag-schedule-hint-#{dag.id}") |> render()
      assert hint =~ "@daily"
      assert hint =~ "Next: 00:00:00"
    end

    test "shows the expression it can't describe as the value", %{
      conn: conn,
      dag: dag,
      dag_def: dag_def
    } do
      {:ok, dag_summary, _html} =
        live_component_isolated(conn, GustWeb.DagSummaryComponent, %{
          id: dag.id,
          dag: dag,
          dag_def: %{dag_def | options: [schedule: "0 9-17 * * *"]}
        })

      assert dag_summary |> element("#dag-schedule-#{dag.id}") |> render() =~ "0 9-17 * * *"

      hint = dag_summary |> element("#dag-schedule-hint-#{dag.id}") |> render()
      assert hint =~ "Next: "
      refute hint =~ "9-17"
    end

    test "shows no next run for @reboot", %{conn: conn, dag: dag, dag_def: dag_def} do
      {:ok, dag_summary, _html} =
        live_component_isolated(conn, GustWeb.DagSummaryComponent, %{
          id: dag.id,
          dag: dag,
          dag_def: %{dag_def | options: [schedule: "@reboot"]}
        })

      assert dag_summary |> element("#dag-schedule-#{dag.id}") |> render() =~ "At startup"

      hint = dag_summary |> element("#dag-schedule-hint-#{dag.id}") |> render()
      assert hint =~ "@reboot"
      refute hint =~ "Next"
    end
  end
end
