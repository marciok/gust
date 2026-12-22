defmodule Gust.CLI do
  @moduledoc """
  Command-line entrypoint for operational Gust tasks.

  This module is invoked by the release wrapper script and dispatches supported
  CLI commands into the application runtime.

  ## Supported commands

  * `trigger_run <dag_name>`: starts the application, looks up the DAG by name,
    creates a run for it, and dispatches that run through the configured
    `Gust.DAG.Run.Trigger` implementation. Returns the run ID as JSON, e.g.
    `{"status":"ok","run_id":42}`.

    Accepts an optional `--run_params` flag with a JSON string payload:

        gust-cli trigger_run my_dag --run_params '{"name": "foo"}'

  * `dag_definition <dag_name>`: returns the DAG definition payload as JSON,
    including the definition load status.

  * `prune_runs <dag_name> [--max-count <n>] [--max-age <duration>] [--status <status>] [--dry-run]`:
    deletes the DAG's finished runs beyond the `n` most recent ones, or that
    finished longer ago than `duration` (e.g. `20.days`; see
    `Gust.Run.Retention`), now. At
    least one of `--max-count` or `--max-age` is required. `--status`
    (`succeeded` or `failed`, repeatable) limits the prune to those statuses;
    it defaults to both. The rules are chosen for this call only: the DAG's
    `runs: [retention: ...]` and the `:run_pruner` schedule don't apply.
    Unfinished runs are never deleted. `--dry-run` deletes nothing and reports
    how many runs would be deleted, e.g.
    `{"status":"ok","dag_name":"my_dag","max_count":100,"dry_run":true,"pruned":120}`.

  Example:

      gust-cli trigger_run my_dag
  """

  alias Gust.DAG.Definition
  alias Gust.DAG.Loader
  alias Gust.DAG.Run.Trigger
  alias Gust.Flows
  alias Gust.Run.Pruner
  alias Gust.Run.Retention
  require Logger

  @prune_switches [
    max_count: :integer,
    max_age: :string,
    status: :keep,
    dry_run: :boolean
  ]
  @prune_usage "usage: prune_runs <dag_name> [--max-count <n>] [--max-age <duration>] " <>
                 "[--status succeeded|failed] [--dry-run]"
  @cli_statuses Map.new(Retention.statuses(), &{Atom.to_string(&1), &1})

  @doc """
  Executes a supported CLI command.

  Currently supported commands:

  * `["trigger_run", dag_name]` — optionally with `--run_params '<json>'`
  * `["dag_definition", dag_name]`
  * `["prune_runs", dag_name, "--max-count", n]` — optionally with `--dry-run`
  """
  def exec(["trigger_run", dag_name]) do
    exec(["trigger_run", dag_name, "--run_params", "{}"])
  end

  def exec(["trigger_run", dag_name, "--run_params", json_string]) do
    load_app()

    run_params = Jason.decode!(json_string)

    dag = Flows.get_dag_by_name(dag_name)
    {:ok, run} = Flows.create_run(%{dag_id: dag.id, params: run_params})
    run = Trigger.dispatch_run(run)

    Logger.warning("Triggered DAG #{dag.name}; Run: #{run.id}")

    Jason.encode!(%{status: :ok, run_id: run.id})
  end

  def exec(["dag_definition", dag_name]) do
    load_app()

    dag = get_dag!(dag_name)
    get_dag_def(dag.id)
  end

  def exec(["prune_runs" | args]) do
    load_app()

    {opts, args} = OptionParser.parse!(args, strict: @prune_switches)
    dry_run = Keyword.get(opts, :dry_run, false)
    retention = prune_retention(opts)

    case {args, Retention.validate(retention)} do
      {[dag_name], :ok} ->
        dag = get_dag!(dag_name)
        pruned = Pruner.prune(dag.id, Retention.new(retention), dry_run: dry_run)

        {statuses, limits} = Keyword.pop(retention, :status)

        limits
        |> Map.new()
        |> Map.merge(%{status: :ok, dag_name: dag_name, dry_run: dry_run, pruned: pruned})
        |> then(&if(statuses, do: Map.put(&1, :statuses, statuses), else: &1))

      {[_dag_name], {:error, message}} ->
        %{status: :error, error: "#{message}. #{@prune_usage}"}

      _invalid ->
        %{status: :error, error: @prune_usage}
    end
    |> Jason.encode!()
  end

  defp prune_retention(opts) do
    statuses = for {:status, status} <- opts, do: Map.get(@cli_statuses, status, status)

    [
      max_count: opts[:max_count],
      max_age: opts[:max_age],
      status: if(statuses != [], do: statuses)
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp get_dag_def(dag_id) do
    case Loader.get_definition(dag_id) do
      {:ok, dag_def} ->
        %{
          status: :ok,
          definition: Definition.to_map(dag_def)
        }

      {:error, error} ->
        %{
          status: :error,
          error: inspect(error)
        }
    end
    |> Jason.encode!()
  end

  defp load_app do
    Application.ensure_all_started(:gust)
  end

  defp get_dag!(name) do
    Flows.get_dag_by_name(name) || raise "There are no DAGs with name: #{name}"
  end
end
