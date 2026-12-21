defmodule Gust.Run.Pruner do
  @default_deletion_batch_size 200

  @moduledoc """
  Deletes old finished runs of DAGs that set a run retention.

  A DAG opts in with `runs: [retention: [...]]` (see `Gust.Run.Retention`):

      runs: [retention: [max_count: 1_000, max_age: "20.days", status: :succeeded]]

  Runs beyond the `max_count` most recent, or that finished longer ago than
  `max_age`, are deleted together with their tasks and logs. `status` limits
  retention to `:succeeded` or `:failed` runs; it defaults to both. Unfinished
  runs are never deleted and don't count toward `max_count`. DAGs without a
  retention keep all runs.

  Pruning runs on a schedule only when the app configures one:

      config :gust, :run_pruner, schedule: "@daily", deletion_batch_size: 200

    * `schedule` - a crontab expression, including shortcuts such as
      `@hourly` or `@daily`. `Gust.DAG.Run.Cron.Scheduler` registers the job,
      so it runs on the leader only and never overlaps itself. Without it
      nothing is deleted, unless `prune/3` is called directly (e.g. by the
      CLI).
    * `deletion_batch_size` - runs deleted per statement. Defaults to
      #{@default_deletion_batch_size}; anything but a positive integer uses the
      default.

  Runs are deleted in batches, each one a single short statement, and every
  batch broadcasts `Gust.PubSub.broadcast_runs_pruned/2` so open dashboards
  drop the deleted runs. The number of runs deleted per DAG is logged.

  Deleting rows doesn't shrink tables on disk: autovacuum makes the space
  reusable, so tables stop growing. Use `VACUUM FULL` or `pg_repack` once to
  reclaim space on instances that are already large.
  """

  require Logger

  alias Crontab.CronExpression
  alias Crontab.CronExpression.Parser
  alias Gust.DAG.Loader
  alias Gust.DAG.Options
  alias Gust.Flows
  alias Gust.PubSub
  alias Gust.Run.Retention

  @doc """
  Returns the configured `schedule`, parsed.

  Returns `:disabled` when it isn't configured, and an error for an invalid
  expression or `@reboot`, which would only prune when the Scheduler starts.
  """
  @spec schedule() :: {:ok, CronExpression.t()} | :disabled | {:error, String.t()}
  def schedule, do: parse_schedule(configured_schedule())

  @doc """
  Returns the `schedule` as configured, or `nil` when it isn't set.
  """
  @spec configured_schedule() :: term()
  def configured_schedule, do: Keyword.get(config(), :schedule)

  @doc """
  Returns the configured `deletion_batch_size`, or the default of
  #{@default_deletion_batch_size} when it's unset or not a positive integer.
  """
  @spec deletion_batch_size() :: pos_integer()
  def deletion_batch_size do
    case Keyword.get(config(), :deletion_batch_size) do
      size when is_integer(size) and size > 0 -> size
      _unset_or_invalid -> @default_deletion_batch_size
    end
  end

  defp config, do: Application.get_env(:gust, :run_pruner, [])

  defp parse_schedule(nil), do: :disabled

  defp parse_schedule(expression) when is_binary(expression) do
    case Parser.parse(expression) do
      {:ok, %CronExpression{reboot: true}} ->
        {:error, "@reboot is not supported, it would only prune when the leader starts"}

      {:ok, schedule} ->
        {:ok, schedule}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp parse_schedule(expression), do: {:error, "expected a string, got: #{inspect(expression)}"}

  @doc """
  Prunes every loaded DAG that sets a retention.

  Returns a map of DAG name to the number of runs deleted.
  """
  @spec prune_all() :: %{String.t() => non_neg_integer()}
  def prune_all do
    Map.new(retained_dags(), fn dag -> {dag.name, prune(dag.dag_id, dag.retention)} end)
  end

  @doc """
  Lists the loaded DAGs that set a retention, sorted by name.
  """
  @spec retained_dags() :: [%{dag_id: integer(), name: String.t(), retention: Retention.t()}]
  def retained_dags do
    for {dag_id, {:ok, dag_def}} <- Loader.get_definitions(),
        retention = Options.retention(dag_def),
        retention != nil do
      %{dag_id: dag_id, name: dag_def.name, retention: retention}
    end
    |> Enum.sort_by(& &1.name)
  end

  @doc """
  Deletes the finished runs of a DAG that break its `retention` rules and
  returns how many were deleted. A `max_age` is measured back from now.

  ## Options

    * `:dry_run` - when `true`, deletes nothing and returns how many runs
      would be deleted. Defaults to `false`.
  """
  @spec prune(integer(), Retention.t(), keyword()) :: non_neg_integer()
  def prune(dag_id, %Retention{} = retention, opts \\ []) do
    rules = %{
      statuses: retention.statuses,
      max_count: retention.max_count,
      finished_before: Retention.cutoff(retention, DateTime.utc_now())
    }

    if Keyword.get(opts, :dry_run, false) do
      Flows.count_prunable_runs(dag_id, rules)
    else
      deleted = delete_batches(dag_id, rules, deletion_batch_size(), 0)

      if deleted > 0 do
        Logger.info(
          "Pruned #{deleted} runs of DAG #{dag_id} (retention: #{Retention.describe(retention)})"
        )
      end

      deleted
    end
  end

  defp delete_batches(dag_id, rules, batch_size, total) do
    case Flows.delete_prunable_runs(dag_id, rules, batch_size) do
      [] ->
        total

      run_ids ->
        PubSub.broadcast_runs_pruned(dag_id, run_ids)
        delete_batches(dag_id, rules, batch_size, total + length(run_ids))
    end
  end
end
