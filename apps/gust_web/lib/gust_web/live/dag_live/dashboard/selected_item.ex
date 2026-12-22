defmodule GustWeb.DagLive.Dashboard.SelectedItem do
  @moduledoc false

  alias Gust.Flows
  alias Gust.Flows.Run
  alias Gust.Flows.Task
  alias Gust.PubSub

  @active_statuses [:running, :retrying, :waiting]
  @pending_statuses [:created, :enqueued]
  @done_statuses [:succeeded, :failed, :skipped, :upstream_failed]
  @settled_status_precedence [
    :enqueued,
    :created,
    :failed,
    :upstream_failed,
    :succeeded,
    :skipped
  ]

  def load(params) do
    params
    |> fetch()
    |> subscribe()
  end

  def attributes(item) do
    {inserted_at, updated_at} = timestamps(item)

    %{
      item_name: name(item),
      item_id: id(item),
      item_status: status(item),
      item_inserted_at: inserted_at,
      item_updated_at: updated_at,
      item_params: params(item),
      item_error: error(item),
      item_result: result(item),
      item_result_size: result_size(item)
    }
  end

  @doc """
  Gets a task for display. Its result is left in the database when its JSON
  text is larger than `max_task_result_size/0`, so the LiveView never
  holds it.
  """
  def get_task!(id), do: Flows.get_task!(id, max_result_bytes: max_task_result_size())

  @doc """
  Largest result, in bytes of JSON text, previewed in the dashboard. Read at
  runtime from the `:max_task_result_size` config of `:gust_web`, so it
  can be set in `config/runtime.exs`; defaults to 100 KB:

      config :gust_web, max_task_result_size: 500_000
  """
  def max_task_result_size,
    do: Application.get_env(:gust_web, :max_task_result_size, 100_000)

  def expanded_items(tasks) when is_list(tasks), do: tasks
  def expanded_items(_item), do: []

  def expanded_ids(item), do: item |> expanded_items() |> Enum.map(& &1.id)

  def expanded(%Task{name: name, run_id: run_id, map_index: index}) when index != nil,
    do: Flows.get_tasks_by_name(name, run_id)

  def expanded(_item), do: []

  @doc """
  Returns the status shown for an item. A group of mapped task instances is
  reduced to one status:

    * `:running` while any instance is running, retrying or waiting, or
      while some have finished and others haven't started, so the group
      doesn't switch to `:created` between batches of instances.
    * `:enqueued` or `:created` while none has started.
    * Once all are done: `:failed` if any failed, else `:upstream_failed` if
      any did, `:skipped` if all were skipped, and `:succeeded` otherwise.

  Outside of running, the first status of `@settled_status_precedence` found
  among the instances wins.
  """
  def status(nil), do: nil
  def status(%Task{status: status}), do: status
  def status(%Run{status: status}), do: status

  def status([%Task{} | _tail] = tasks) do
    statuses = MapSet.new(tasks, & &1.status)

    if in_progress?(statuses),
      do: :running,
      else: Enum.find(@settled_status_precedence, &MapSet.member?(statuses, &1))
  end

  defp in_progress?(statuses) do
    any_of?(statuses, @active_statuses) or
      (any_of?(statuses, @pending_statuses) and any_of?(statuses, @done_statuses))
  end

  defp any_of?(statuses, group), do: Enum.any?(group, &MapSet.member?(statuses, &1))

  @doc """
  Progress of a group of mapped task instances: how many are done (succeeded,
  failed, skipped or upstream failed) out of the total. Tasks loaded for the
  run history stand for `status_count` instances each.
  """
  def progress(tasks) do
    Enum.reduce(tasks, %{done: 0, total: 0}, fn task, acc ->
      count = task.status_count || 1
      done = if task.status in @done_statuses, do: count, else: 0
      %{done: acc.done + done, total: acc.total + count}
    end)
  end

  @doc """
  Breadcrumb for the selected item title: `{parent_label, parent_params, label}`.
  The parent is the closest one only: the mapped task group for a mapped
  instance, the run for a task or a mapped task group, and the DAG for a run.
  `parent_params` are the dashboard query params selecting the parent, empty
  for the DAG.
  """
  def crumb(%Task{name: name, run_id: run_id, map_index: index}) when index != nil,
    do: {name, [{"run_id", run_id}, {"task_name", name}], "[#{index}]"}

  def crumb(%Task{name: name, run_id: run_id}), do: {"Run #{run_id}", [{"run_id", run_id}], name}

  def crumb([%Task{name: name, run_id: run_id} | _tail]),
    do: {"Run #{run_id}", [{"run_id", run_id}], name}

  def crumb(%Run{id: id}), do: {nil, [], "Run #{id}"}

  def run_id(nil), do: nil
  def run_id(%Run{id: id}), do: id
  def run_id(%Task{run_id: run_id}), do: run_id
  def run_id([%Task{run_id: run_id} | _tail]), do: run_id

  def task_names(%Task{name: name}), do: [name]
  def task_names([%Task{name: name} | _tail]), do: [name]
  def task_names(_item), do: []

  def task_group_selected?(nil, _tasks), do: false

  def task_group_selected?([%Task{run_id: run_id, name: name} | _tail], tasks),
    do: same_task_group?(tasks, run_id, name)

  def task_group_selected?(%Task{run_id: run_id, name: name}, tasks),
    do: same_task_group?(tasks, run_id, name)

  def task_group_selected?(_item, _tasks), do: false

  defp fetch(%{"run_id" => run_id, "task_name" => task_name, "task_index" => task_index}),
    do:
      Flows.get_task_by_name(task_name, run_id, task_index,
        max_result_bytes: max_task_result_size()
      )

  defp fetch(%{"run_id" => run_id, "task_name" => task_name}) do
    case Flows.get_tasks_by_name(task_name, run_id, :omit_payloads) do
      [] -> nil
      [task] when is_nil(task.map_index) -> get_task!(task.id)
      tasks -> tasks
    end
  end

  defp fetch(%{"run_id" => run_id}), do: Flows.get_run_with_statuses!(run_id)
  defp fetch(_params), do: nil

  defp subscribe(nil), do: nil

  defp subscribe(%Task{id: task_id} = task) do
    PubSub.subscribe_task(task_id)
    PubSub.subscribe_run(task.run_id)
    task
  end

  defp subscribe(%Run{id: run_id} = run) do
    PubSub.subscribe_run(run_id)
    run
  end

  defp subscribe([%Task{run_id: run_id} | _tail] = tasks) do
    PubSub.subscribe_run(run_id)
    tasks
  end

  defp name(nil), do: nil
  defp name(%Task{name: name, map_index: nil}), do: name
  defp name(%Task{name: name, map_index: index}), do: "#{name} [#{index}]"
  defp name(%Run{id: id}), do: "Run #{id}"
  defp name([%Task{name: name} | _tail]), do: "#{name} []"

  defp id(nil), do: nil
  defp id(%Task{id: id}), do: id
  defp id(%Run{id: id}), do: id
  defp id([%Task{} | _tail]), do: nil

  defp timestamps(nil), do: {nil, nil}

  defp timestamps(%Task{inserted_at: inserted_at, updated_at: updated_at}),
    do: {inserted_at, updated_at}

  defp timestamps(%Run{inserted_at: inserted_at, updated_at: updated_at}),
    do: {inserted_at, updated_at}

  defp timestamps([%Task{} | _tail]), do: {nil, nil}

  defp params(nil), do: nil
  defp params(%Task{params: params}), do: params
  defp params(%Run{params: params}), do: params
  defp params([%Task{} | _tail]), do: %{}

  defp error(nil), do: nil
  defp error(%Task{error: error}), do: error
  defp error(%Run{}), do: %{}
  defp error([%Task{} | _tail]), do: %{}

  defp result(nil), do: nil
  defp result(%Task{result: result}), do: result
  defp result(%Run{}), do: %{}
  defp result([%Task{} | _tail]), do: %{}

  defp result_size(%Task{result_size: size}), do: size
  defp result_size(_item), do: nil

  defp same_task_group?(tasks, run_id, name),
    do: Enum.any?(tasks, &(&1.run_id == run_id and &1.name == name))
end
