defmodule GustWeb.DagLive.Dashboard do
  alias __MODULE__.{ActionsModal, Logs, MappedTasks, SelectedItem, TaskActions, UpdateBatcher}
  alias Gust.DAG.Loader
  alias Gust.DAG.Run.ErrorReporter.ExternalReference
  alias Gust.DAG.Run.Trigger
  alias Gust.Flows
  alias Gust.Flows.Dag
  alias Gust.Flows.Run
  alias Gust.Flows.Task
  alias Gust.PubSub
  alias GustWeb.DagLive.TriggerMessage
  alias GustWeb.HealthCheckComponent
  alias GustWeb.Mermaid
  alias GustWeb.Pagination
  use GustWeb, :live_view

  @page_size 30
  @impl true
  def mount(params, _session, socket) do
    pinned_run_id = params["pinned_run_id"]
    page = if pinned_run_id, do: 1, else: Pagination.parse_page(params["page"])
    dag = load_dag(page, params["name"], pinned_run_id)

    dag_def = Loader.get_definition(dag.id)

    case dag_def do
      {:ok, dag_def} ->
        mount_success(socket, dag, dag_def, params, page, pinned_run_id)

      {:error, _error} ->
        mount_error(socket, dag)
    end
  end

  defp task_cell_data(dag_def, task_name, tasks_by_name, selected_item) do
    task_instances = Map.get(tasks_by_name, task_name, [])

    if task_instances != [] do
      status = task_group_status(dag_def, task_name, task_instances)

      %{
        status: status,
        selected: SelectedItem.task_group_selected?(selected_item, task_instances),
        progress:
          if(status == :running and mapped_task?(dag_def, task_name),
            do: SelectedItem.progress(task_instances)
          )
      }
    end
  end

  defp task_group_status(dag_def, task_name, [%Task{status: status} | _tail] = task_instances) do
    if mapped_task?(dag_def, task_name),
      do: SelectedItem.status(task_instances),
      else: status
  end

  defp load_dag(page, name, nil) do
    offset = (page - 1) * @page_size

    Flows.get_dag_with_statuses!(name, limit: @page_size, offset: offset)
  end

  defp load_dag(_page, name, pinned_run_id) do
    Flows.get_dag_with_statuses!(name,
      limit: @page_size,
      pinned_run_id: pinned_run_id
    )
  end

  defp mount_success(socket, %Dag{runs: runs} = dag, dag_def, params, page, pinned_run_id) do
    selected_item = SelectedItem.load(params)
    mermaid_task_statuses = run_task_statuses(dag_def, runs, selected_item)

    if connected?(socket), do: subscribe_updates(dag, runs)

    {:ok,
     socket
     |> assign(:dag_def, dag_def)
     |> assign(:page, page)
     |> assign(:pinned_run_id, pinned_run_id)
     |> assign(:error, {})
     |> assign(:dag, dag)
     |> assign(:selected_item, selected_item)
     |> assign(:mermaid_task_statuses, mermaid_task_statuses)
     |> assign(SelectedItem.attributes(selected_item))
     |> assign(:reload_dag_file, {dag_def.file_path, time()})
     |> assign(:mapped_task_status_options, status_filter_options(Task))
     |> assign(:selected_task_ids, [])
     |> assign_logs(Logs.load(selected_item, "", nil))
     |> assign(:expanded_item_ids, SelectedItem.expanded_ids(selected_item))
     |> UpdateBatcher.init()
     |> stream(:runs, runs |> Enum.reverse())}
  end

  def get_expanded(item), do: SelectedItem.expanded(item)

  defp mount_error(socket, dag) do
    {:ok,
     socket
     |> put_flash(:warning, "Syntax error! on #{dag.name}")
     |> push_navigate(to: ~g"/dags")}
  end

  defp handle_page(page, :next), do: page + 1
  defp handle_page(1, :prev), do: 1
  defp handle_page(page, :prev), do: page - 1

  defp subscribe_updates(dag, runs) do
    Enum.each(runs, fn run -> PubSub.subscribe_run(run.id) end)
    PubSub.subscribe_runs_for_dag(dag.id)
    PubSub.subscribe_file(dag.name)
  end

  def time, do: DateTime.utc_now() |> strftime()

  defp mermaid_chart(tasks, nil, _selected_item), do: Mermaid.chart(tasks)

  defp mermaid_chart(tasks, selected_run_statuses, selected_item) do
    task_statuses =
      Map.new(tasks, fn {name, _task} ->
        {name, Map.get(selected_run_statuses, name, :none)}
      end)

    Mermaid.chart(tasks, task_statuses, SelectedItem.task_names(selected_item))
  end

  defp run_task_statuses(_dag_def, _runs, nil), do: nil

  defp run_task_statuses(dag_def, _runs, %Run{tasks: tasks}) do
    task_statuses(dag_def, tasks)
  end

  defp run_task_statuses(dag_def, runs, selected_item) do
    case Enum.find(runs, &(&1.id == SelectedItem.run_id(selected_item))) do
      %Run{tasks: tasks} -> task_statuses(dag_def, tasks)
      nil -> selected_task_statuses(dag_def, selected_item)
    end
  end

  defp selected_task_statuses(_dag_def, %Task{name: name, status: status}),
    do: %{name => status}

  defp selected_task_statuses(dag_def, tasks) when is_list(tasks),
    do: task_statuses(dag_def, tasks)

  defp task_statuses(dag_def, tasks) do
    tasks
    |> Enum.group_by(& &1.name)
    |> Map.new(fn {name, task_instances} ->
      {name, task_group_status(dag_def, name, task_instances)}
    end)
  end

  defp read_code({file_path, _reload_time}), do: File.read!(file_path)
  defp reload_time({_file_path, reload_time}), do: reload_time

  defp code_language(%{file_path: file_path}) do
    case Path.extname(file_path) do
      extension when extension in [".yml", ".yaml"] -> "yaml"
      ".py" -> "python"
      _extension -> "elixir"
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    status = Map.get(params, "mapped_task_status", "")
    page = params["mapped_task_page"]
    tasks = SelectedItem.expanded_items(socket.assigns.selected_item)

    {:noreply,
     socket
     |> assign_mapped_task_status(status)
     |> assign(:mapped_task_page, if(page, do: Pagination.parse_page(page)))
     |> clear_task_selection()
     |> stream_mapped_tasks(tasks, status)}
  end

  @impl true
  def handle_event("filter_mapped_task_status", %{"status" => status}, socket) do
    {:noreply, push_patch(socket, to: mapped_tasks_path(socket, nil, status))}
  end

  @impl true
  def handle_event("select_mapped_tasks", params, socket) do
    selected_ids = MappedTasks.selected_ids(socket.assigns.selected_item, params)

    {:noreply,
     socket
     |> assign(:selected_task_ids, selected_ids)
     |> assign_task_selection_form()
     |> stream_mapped_tasks(socket.assigns.selected_item, socket.assigns.mapped_task_status)}
  end

  @impl true
  def handle_event("select_all_mapped_tasks", _params, socket) do
    selected_ids =
      if socket.assigns.all_tasks_selected?,
        do: [],
        else: Enum.map(socket.assigns.visible_mapped_tasks, & &1.id)

    {:noreply,
     socket
     |> assign(:selected_task_ids, selected_ids)
     |> assign_task_selection_form()
     |> stream_mapped_tasks(socket.assigns.selected_item, socket.assigns.mapped_task_status)}
  end

  @impl true
  def handle_event("select_mapped_task_page", %{"page" => page}, socket) do
    page = Pagination.parse_page(page)
    path = mapped_tasks_path(socket, page, socket.assigns.mapped_task_status)

    {:noreply, push_patch(socket, to: path)}
  end

  @impl true
  def handle_event("cancel", _params, socket) do
    socket =
      case socket.assigns.selected_item do
        %Task{} = task ->
          {flash_kind, flash_msg} = TaskActions.cancel(TaskActions.reload(task))
          put_flash(socket, flash_kind, flash_msg)

        [%Task{} | _tasks] ->
          cancel_selected_tasks(socket, selected_mapped_tasks(socket))
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("restart", _params, socket) do
    socket =
      case socket.assigns.selected_item do
        %Task{} = task ->
          {flash_kind, flash_msg} =
            TaskActions.restart(socket.assigns.dag_def.tasks, TaskActions.reload(task))

          put_flash(socket, flash_kind, flash_msg)

        %Run{} = run ->
          run = Trigger.reset_run(run)
          put_flash(socket, :info, "Run: #{run.id} was restarted")

        [%Task{} | _tasks] ->
          restart_selected_tasks(socket, selected_mapped_tasks(socket))
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("restart_all", _params, socket) do
    socket =
      case socket.assigns.selected_item do
        [%Task{} | _tasks] = tasks ->
          {flash_kind, flash_msg} = TaskActions.restart_group(socket.assigns.dag_def.tasks, tasks)

          put_flash(socket, flash_kind, flash_msg)
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("filter_logs", %{"level" => level}, socket) do
    {:noreply, assign_logs(socket, Logs.load(socket.assigns.selected_item, level, nil))}
  end

  @impl true
  def handle_event("select_log_page", %{"page" => page}, socket) do
    page = Pagination.parse_page(page)
    logs = Logs.load(socket.assigns.selected_item, socket.assigns.log_paging.level, page)

    {:noreply, assign_logs(socket, logs)}
  end

  @impl true
  def handle_event("show_mapped_task", %{"task-id" => task_id}, socket) do
    task = Flows.get_task!(task_id)

    path =
      dashboard_item_path(
        socket.assigns.dag_def.name,
        task.run_id,
        socket.assigns.page,
        socket.assigns.pinned_run_id,
        [{"task_name", task.name}, {"task_index", task.map_index}]
      )

    {:noreply, push_navigate(socket, to: path)}
  end

  @impl true
  def handle_info({:trigger_run, dag_id, params}, socket) do
    {:ok, run} = Flows.create_run(%{dag_id: dag_id, params: params})

    Trigger.dispatch_run(run)
    run = Flows.get_run_with_statuses!(run.id)
    dag = Flows.get_dag!(dag_id)

    pinned? = not is_nil(socket.assigns.pinned_run_id)
    {kind, message} = TriggerMessage.flash(dag, run, pinned?: pinned?)

    socket =
      if pinned?, do: socket, else: stream_insert(socket, :runs, run)

    {:noreply, put_flash(socket, kind, message)}
  end

  @impl true
  def handle_info({:task, :updated, %{task_id: task_id}}, socket) do
    {:noreply, assign_tasks_reload(socket, MapSet.new([task_id]))}
  end

  @impl true
  def handle_info({:task, :log, %{task_id: task_id, log_id: log_id}}, socket) do
    socket =
      if socket.assigns.item_id == task_id do
        {paging, action} = Logs.add(socket.assigns.log_paging, Flows.get_log!(log_id))

        socket
        |> assign(:log_paging, paging)
        |> apply_log_action(action)
      else
        socket
      end

    {:noreply, socket}
  end

  @impl true
  def handle_info(
        {:dag, :file_updated,
         %{action: "reload", dag_name: _name, parse_result: {:error, error}}},
        socket
      ) do
    dag_def = socket.assigns.dag_def

    {:noreply,
     socket
     |> assign(:error, error)
     |> assign(:reload_dag_file, {dag_def.file_path, time()})}
  end

  @impl true
  def handle_info(
        {:dag, :file_updated, %{action: "reload", dag_name: _name, parse_result: {:ok, dag_def}}},
        socket
      ) do
    {:noreply,
     socket
     |> assign(:dag_def, dag_def)
     |> assign(:error, {})
     |> assign(:reload_dag_file, {dag_def.file_path, time()})}
  end

  @impl true
  def handle_info(
        {:dag, :run_started, %{run_id: _run_id}},
        %{assigns: %{pinned_run_id: pinned_run_id}} = socket
      )
      when not is_nil(pinned_run_id) do
    {:noreply, socket}
  end

  def handle_info(
        {:dag, :run_started, %{run_id: run_id}},
        socket
      ) do
    run = Flows.get_run_with_statuses!(run_id)
    PubSub.subscribe_run(run_id)

    {:noreply, stream_insert(socket, :runs, run)}
  end

  @impl true
  def handle_info(
        {:dag, :run_status, %{run_id: run_id, status: _status, task_id: task_id}},
        socket
      ) do
    {:noreply, UpdateBatcher.enqueue(socket, run_id, task_id, &apply_run_update/3)}
  end

  def handle_info(:flush_run_updates, socket) do
    {:noreply, UpdateBatcher.flush(socket, &apply_run_update/3)}
  end

  @impl true
  def handle_info({:dag, :runs_pruned, %{run_ids: run_ids}}, socket) do
    if viewing_pruned_run?(socket.assigns, run_ids) do
      {:noreply,
       socket
       |> put_flash(:warning, "The selected run was deleted by the DAG's run retention")
       |> push_navigate(to: ~g"/dags/#{socket.assigns.dag.name}/dashboard")}
    else
      {:noreply,
       run_ids
       |> Enum.reduce(socket, &stream_delete(&2, :runs, %Run{id: &1}))
       |> UpdateBatcher.drop(run_ids)
       |> put_flash(:info, "#{length(run_ids)} run(s) was deleted by the DAG's run retention")}
    end
  end

  defp viewing_pruned_run?(assigns, run_ids) do
    SelectedItem.run_id(assigns.selected_item) in run_ids or
      assigns.pinned_run_id in Enum.map(run_ids, &to_string/1)
  end

  defp assign_run_reload(socket, run) do
    if socket.assigns.item_id == run.id do
      socket
      |> assign(:selected_item, run)
      |> assign_item_attrs(run)
    else
      socket
    end
  end

  defp apply_run_update(socket, run_id, task_ids) do
    run = Flows.get_run_with_statuses!(run_id)

    socket =
      if MapSet.member?(task_ids, nil), do: assign_run_reload(socket, run), else: socket

    socket = assign_tasks_reload(socket, MapSet.delete(task_ids, nil))

    socket =
      if SelectedItem.run_id(socket.assigns.selected_item) == run.id do
        assign(socket, :mermaid_task_statuses, task_statuses(socket.assigns.dag_def, run.tasks))
      else
        socket
      end

    stream_insert(socket, :runs, run)
  end

  defp assign_tasks_reload(socket, task_ids) do
    expanded_ids = MapSet.new(socket.assigns.expanded_item_ids)

    cond do
      not MapSet.disjoint?(task_ids, expanded_ids) ->
        [%Task{name: name, run_id: run_id} | _tasks] = socket.assigns.selected_item
        tasks = Flows.get_tasks_by_name(name, run_id, :omit_payloads)

        socket
        |> assign(:selected_item, tasks)
        |> assign(:item_status, SelectedItem.status(tasks))
        |> stream_mapped_tasks(tasks, socket.assigns.mapped_task_status, incremental: true)

      MapSet.member?(task_ids, socket.assigns.item_id) ->
        task = SelectedItem.get_task!(socket.assigns.item_id)

        socket
        |> assign(:selected_item, task)
        |> assign_item_attrs(task)

      true ->
        socket
    end
  end

  defp format_bytes(bytes), do: "#{Float.round(bytes / 1_000, 1)} KB"

  defp assign_logs(socket, {logs, paging}) do
    socket
    |> assign(:log_paging, paging)
    |> assign(:empty_logs, logs == [])
    |> stream(:logs, logs, reset: true)
  end

  defp apply_log_action(socket, :none), do: socket

  defp apply_log_action(socket, {:insert, log}),
    do: socket |> stream_insert(:logs, log) |> assign(:empty_logs, false)

  defp apply_log_action(socket, {:reset, logs}),
    do: socket |> stream(:logs, logs, reset: true) |> assign(:empty_logs, false)

  defp selected_run_class(run_id, selected_item) do
    if run_id == SelectedItem.run_id(selected_item), do: "selected-run", else: ""
  end

  defp dashboard_item_path(name, run_id, page, pinned_run_id, extra_params \\ []) do
    query_params =
      [{"run_id", run_id}] ++
        extra_params ++ history_position_params(page, pinned_run_id)

    query = URI.encode_query(query_params)
    ~g"/dags/#{name}/dashboard?#{query}"
  end

  defp mapped_tasks_path(socket, mapped_task_page, status) do
    [%Task{name: name, run_id: run_id} | _tasks] = socket.assigns.selected_item

    extra_params =
      Enum.reject(
        [
          {"task_name", name},
          {"mapped_task_status", status},
          {"mapped_task_page", mapped_task_page}
        ],
        fn {_key, value} -> value in [nil, ""] end
      )

    dashboard_item_path(
      socket.assigns.dag_def.name,
      run_id,
      socket.assigns.page,
      socket.assigns.pinned_run_id,
      extra_params
    )
  end

  attr :item, :any, required: true
  attr :dag_name, :string, required: true
  attr :page, :integer, required: true
  attr :pinned_run_id, :any, required: true

  defp item_title(assigns) do
    {parent, parent_params, label} = SelectedItem.crumb(assigns.item)

    query =
      URI.encode_query(
        parent_params ++ history_position_params(assigns.page, assigns.pinned_run_id)
      )

    assigns =
      assigns
      |> assign(:parent, parent || assigns.dag_name)
      |> assign(:parent_path, ~g"/dags/#{assigns.dag_name}/dashboard?#{query}")
      |> assign(:label, label)

    ~H"""
    <h3 id="selected-item-title" class="dag-card__title text-base breadcrumbs p-0">
      <ul>
        <li>
          <.link id="selected-item-parent-link" navigate={@parent_path} class="font-normal">
            {@parent}
          </.link>
        </li>
        <li id="selected-item-label">{@label}</li>
      </ul>
    </h3>
    """
  end

  defp history_position_params(page, nil), do: [{"page", page}]
  defp history_position_params(_page, pinned_run_id), do: [{"pinned_run_id", pinned_run_id}]

  defp mapped_task?(dag_def, task_name) do
    dag_def.tasks[task_name][:map_over] != nil
  end

  defp format_stacktrace(stacktrace) do
    Enum.map_join(stacktrace, "\n", fn frame ->
      call = "#{frame["module"]}.#{frame["function"]}/#{frame["arity"]}"

      location =
        [frame["file"], frame["line"], frame["column"]]
        |> Enum.reject(&is_nil/1)
        |> Enum.join(":")

      if location == "", do: call, else: "#{location} #{call}"
    end)
  end

  defp selected_mapped_tasks(socket) do
    MappedTasks.select(socket.assigns.selected_item, socket.assigns.selected_task_ids)
  end

  defp assign_mapped_task_status(socket, status) do
    socket
    |> assign(:mapped_task_status, status)
    |> assign(:mapped_task_status_form, to_form(%{"status" => status}))
  end

  defp assign_task_selection_form(socket) do
    task_ids = Enum.map(socket.assigns.selected_task_ids, &to_string/1)
    assign(socket, :task_selection_form, to_form(%{"task_ids" => task_ids}))
  end

  defp clear_task_selection(socket) do
    socket
    |> assign(:selected_task_ids, [])
    |> assign_task_selection_form()
  end

  defp stream_mapped_tasks(socket, tasks, status, opts \\ []) do
    paging = MappedTasks.paging(tasks, status, socket.assigns.mapped_task_page)
    visible = MappedTasks.visible(tasks, status, paging)

    previous = Map.get(socket.assigns, :visible_mapped_tasks, [])

    socket
    |> assign(:mapped_task_count, tasks |> MappedTasks.filter(status) |> length())
    |> assign(:mapped_task_paging, paging)
    |> assign(:visible_mapped_tasks, visible)
    |> assign(
      :all_tasks_selected?,
      MappedTasks.all_selected?(visible, socket.assigns.selected_task_ids)
    )
    |> update_mapped_task_stream(previous, visible, opts)
  end

  defp update_mapped_task_stream(socket, previous, visible, opts) do
    same_rows? = Enum.map(previous, & &1.id) == Enum.map(visible, & &1.id)

    if opts[:incremental] && same_rows? do
      socket |> insert_mapped_tasks(previous, visible)
    else
      socket |> stream(:mapped_tasks, visible, dom_id: &mapped_task_dom_id/1, reset: true)
    end
  end

  defp insert_mapped_tasks(socket, previous, visible) do
    previous
    |> Enum.zip(visible)
    |> Enum.reduce(socket, fn {old, task}, acc ->
      if mapped_task_row(old) == mapped_task_row(task),
        do: acc,
        else: stream_insert(acc, :mapped_tasks, task)
    end)
  end

  defp mapped_task_row(task), do: {task.id, task.map_index, task.status, task.updated_at}

  defp mapped_task_dom_id(task), do: "mapped-task-run-#{task.id}"

  defp cancel_selected_tasks(socket, selected_tasks) do
    socket = reset_mapped_tasks(socket)

    flash =
      selected_tasks |> TaskActions.filter(:mapped_cancellable?) |> TaskActions.cancel_many()

    put_task_flash(socket, flash)
  end

  defp restart_selected_tasks(socket, selected_tasks) do
    socket = reset_mapped_tasks(socket)
    tasks = TaskActions.filter(selected_tasks, :restartable?)
    flash = TaskActions.restart_many(socket.assigns.dag_def.tasks, tasks)
    put_task_flash(socket, flash)
  end

  defp put_task_flash(socket, nil), do: socket
  defp put_task_flash(socket, {flash_kind, message}), do: put_flash(socket, flash_kind, message)

  defp reset_mapped_tasks(socket) do
    socket
    |> clear_task_selection()
    |> stream_mapped_tasks(socket.assigns.selected_item, socket.assigns.mapped_task_status)
  end

  defp assign_item_attrs(socket, selected_item) do
    assign(socket, SelectedItem.attributes(selected_item))
  end
end
