defmodule GustWeb.Dashboard.TaskResultTest do
  use GustWeb.ConnCase

  import Gust.FlowsFixtures

  test "serves the task result as JSON", %{conn: conn} do
    dag = dag_fixture(%{name: "result_dag"})
    run = run_fixture(%{dag_id: dag.id})
    task = task_fixture(%{run_id: run.id, name: "saved", result: %{"stdout" => "ok"}})

    conn = get(conn, ~g"/tasks/#{task.id}/result")

    assert conn.status == 200
    assert [content_type] = get_resp_header(conn, "content-type")
    assert content_type =~ "application/json"
    assert Jason.decode!(conn.resp_body) == %{"stdout" => "ok"}
  end

  test "responds 404 for a missing task", %{conn: conn} do
    assert get(conn, ~g"/tasks/-1/result").status == 404
  end

  test "responds 404 for a non-numeric id", %{conn: conn} do
    assert get(conn, ~g"/tasks/abc/result").status == 404
  end
end
