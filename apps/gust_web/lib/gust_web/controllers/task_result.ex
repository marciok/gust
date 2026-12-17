defmodule GustWeb.Dashboard.TaskResult do
  @moduledoc """
  Serves a task's full result as JSON outside the LiveView, for results too
  large to preview in the dashboard. The JSON text is pretty-printed by the
  database and sent as is, so the result is never decoded in Elixir.
  """

  import Plug.Conn

  def init(action), do: action

  def call(%Plug.Conn{path_params: %{"id" => id}} = conn, :show) do
    case Integer.parse(id) do
      {task_id, ""} -> send_result(conn, Gust.Flows.get_task_result_json(task_id))
      _invalid -> send_result(conn, nil)
    end
  end

  defp send_result(conn, nil) do
    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(404, "Task not found")
    |> halt()
  end

  defp send_result(conn, json) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(200, json)
    |> halt()
  end
end
