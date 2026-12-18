defmodule GustWeb.DagLive.Index do
  @moduledoc """
  Lists DAGs sorted by name, searchable by name and paginated. The search, the
  recent failures filter and the page live in the URL. Recent runs are only
  loaded for the DAGs on the page, unless the failures filter needs them all.
  """

  alias Gust.DAG.Loader
  alias Gust.DAG.Run.Trigger
  alias Gust.Flows
  alias Gust.PubSub
  alias GustWeb.DagLive.TriggerMessage
  alias GustWeb.Pagination
  use GustWeb, :live_view

  @default_page_size 20

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: PubSub.subscribe_all_files("update")

    {:ok, assign(socket, :page_title, "DAGs Listing")}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    search = params |> Map.get("search", "") |> String.trim()
    failed_runs_only? = params["failed_runs_only"] == "true"

    {:noreply,
     socket
     |> assign(:search, search)
     |> assign(:failed_runs_only?, failed_runs_only?)
     |> assign(:page, Pagination.parse_page(params["page"]))
     |> assign(
       :filter_form,
       to_form(%{"search" => search, "failed_runs_only" => failed_runs_only?}, as: :filters)
     )
     |> load_page()}
  end

  @impl true
  def handle_event("filter_dags", %{"filters" => filters}, socket) do
    search = filters |> Map.get("search", "") |> String.trim()
    failed_runs_only? = filters["failed_runs_only"] == "true"

    {:noreply, push_patch(socket, to: dags_path(search, failed_runs_only?, 1))}
  end

  @impl true
  def handle_event("select_page", %{"page" => page}, socket) do
    %{search: search, failed_runs_only?: failed_runs_only?} = socket.assigns
    page = Pagination.parse_page(page)

    {:noreply, push_patch(socket, to: dags_path(search, failed_runs_only?, page))}
  end

  @impl true
  def handle_event("trigger_run", %{"id" => id}, socket) do
    dag_id = String.to_integer(id)
    {:ok, run} = Flows.create_run(%{dag_id: dag_id})

    run = Flows.get_run_with_tasks!(run.id) |> Trigger.dispatch_run()
    dag = Flows.get_dag!(dag_id)

    {kind, message} = TriggerMessage.flash(dag, run)

    {:noreply, put_flash(socket, kind, message)}
  end

  @impl true
  def handle_info({:dag, :file_updated, _update}, socket) do
    {:noreply, load_page(socket)}
  end

  @doc """
  How many DAGs the index lists per page. Configure with
  `config :gust_web, :dag_page_size, 20`.
  """
  def page_size, do: Application.get_env(:gust_web, :dag_page_size, @default_page_size)

  defp load_page(socket) do
    %{search: search, failed_runs_only?: failed_runs_only?, page: page} = socket.assigns
    size = page_size()
    {valid, broken} = Loader.get_definitions() |> Enum.split_with(&match?({_id, {:ok, _def}}, &1))

    valid =
      valid
      |> Enum.filter(fn {_id, {:ok, dag_def}} -> name_matches?(dag_def.name, search) end)
      |> Enum.sort_by(fn {_id, {:ok, dag_def}} -> dag_def.name end)

    candidates = candidates(valid, failed_runs_only?)
    count = length(candidates)
    total = Pagination.total_pages(count, size)
    page = min(page, total)

    dags =
      candidates
      |> Enum.slice((page - 1) * size, size)
      |> with_runs(failed_runs_only?)

    socket
    |> assign(:dag_count, count)
    |> assign(:paging, %{page: page, total: total, size: size})
    |> stream(:dags, dags, reset: true)
    |> stream(:broken_dags, broken_dags(broken, search), reset: true)
  end

  defp candidates(valid, false), do: valid

  defp candidates(valid, true),
    do: valid |> with_recent_runs() |> Enum.filter(&failed_recently?(&1.dag))

  defp with_runs(page_defs, false), do: with_recent_runs(page_defs)
  defp with_runs(page_dags, true), do: page_dags

  defp with_recent_runs(defs) do
    dags_by_id =
      defs
      |> Enum.map(fn {id, _result} -> id end)
      |> Flows.get_dags_with_recent_runs()
      |> Map.new(&{&1.id, &1})

    for {id, {:ok, dag_def}} <- defs do
      dag = Map.fetch!(dags_by_id, id)
      %{id: dag.name, dag: dag, dag_def: dag_def, recent_runs: dag.runs}
    end
  end

  defp broken_dags(broken, search) do
    errors = Map.new(broken, fn {id, {:error, error}} -> {id, error} end)

    errors
    |> Map.keys()
    |> Flows.get_dags_with_recent_runs()
    |> Enum.filter(&name_matches?(&1.name, search))
    |> Enum.sort_by(& &1.name)
    |> Enum.map(&%{id: &1.name, dag: &1, error: Map.fetch!(errors, &1.id)})
  end

  defp name_matches?(_name, ""), do: true

  defp name_matches?(name, search),
    do: String.contains?(String.downcase(name), String.downcase(search))

  defp failed_recently?(dag), do: Enum.any?(dag.runs, &(&1.status == :failed))

  defp empty_message("", false), do: "No DAGs found."

  defp empty_message("", true),
    do: "No DAGs have failures among their ten most recent runs."

  defp empty_message(search, false), do: "No DAGs match \"#{search}\"."

  defp empty_message(search, true),
    do: "No DAGs matching \"#{search}\" have failures among their ten most recent runs."

  defp dags_path(search, failed_runs_only?, page) do
    query =
      [{"search", search}, {"failed_runs_only", failed_runs_only? && "true"}, {"page", page}]
      |> Enum.reject(fn {_key, value} -> value in ["", false, nil, 1] end)
      |> URI.encode_query()

    if query == "", do: ~g"/dags", else: ~g"/dags?#{query}"
  end
end
