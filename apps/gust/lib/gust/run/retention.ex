defmodule Gust.Run.Retention do
  @moduledoc """
  The run retention rules of a DAG, set with `runs: [retention: [...]]`:

    * `max_count: n` - keeps the `n` most recent runs.
    * `max_age: "20.days"` - keeps runs that finished within the duration,
      written `<n>.<unit>` with a unit of `minute`, `hour`, `day` or `week`,
      singular or plural: `"30.minutes"`, `"12.hours"`, `"1.day"`,
      `"2.weeks"`. A run's age is measured from when it finished, its
      `updated_at`.
    * `status: :succeeded | :failed | [...]` - the statuses retention applies
      to. Defaults to both. Runs with other statuses are never deleted and
      don't count toward `max_count`.

  At least one of `max_count` or `max_age` is required. When both are set, a
  run is deleted when it breaks either rule. Only finished (`:succeeded` or
  `:failed`) runs are ever deleted.

      runs: [retention: [max_count: 1_000, max_age: "20.days", status: :succeeded]]
  """

  @statuses [:succeeded, :failed]
  @keys [:max_count, :max_age, :status]
  @unit_seconds %{
    "minute" => 60,
    "minutes" => 60,
    "hour" => 3_600,
    "hours" => 3_600,
    "day" => 86_400,
    "days" => 86_400,
    "week" => 604_800,
    "weeks" => 604_800
  }

  @enforce_keys [:statuses]
  defstruct max_count: nil, max_age: nil, statuses: @statuses

  @type t :: %__MODULE__{
          max_count: pos_integer() | nil,
          max_age: String.t() | nil,
          statuses: [:succeeded | :failed, ...]
        }

  @doc "The keys accepted in `runs: [retention: [...]]`."
  @spec keys() :: [atom()]
  def keys, do: @keys

  @doc "The run statuses retention can apply to."
  @spec statuses() :: [:succeeded | :failed]
  def statuses, do: @statuses

  @doc """
  Validates the values of a retention keyword list whose keys are already
  known to be in `keys/0`.
  """
  @spec validate(keyword()) :: :ok | {:error, String.t()}
  def validate(retention) do
    with :ok <- require_a_limit(retention),
         :ok <- validate_max_count(Keyword.fetch(retention, :max_count)),
         :ok <- validate_max_age(Keyword.fetch(retention, :max_age)) do
      validate_status(Keyword.fetch(retention, :status))
    end
  end

  @doc """
  Builds the rules from a retention keyword list that passed `validate/1`.
  """
  @spec new(keyword()) :: t()
  def new(retention) do
    %__MODULE__{
      max_count: retention[:max_count],
      max_age: retention[:max_age],
      statuses: retention |> Keyword.get(:status, @statuses) |> List.wrap() |> Enum.uniq()
    }
  end

  @doc """
  Returns the time before which a finished run is too old to keep, or `nil`
  when the rules set no `max_age`.
  """
  @spec cutoff(t(), DateTime.t()) :: DateTime.t() | nil
  def cutoff(%__MODULE__{max_age: nil}, _now), do: nil

  def cutoff(%__MODULE__{max_age: max_age}, now) do
    {:ok, seconds} = max_age_seconds(max_age)
    DateTime.add(now, -seconds)
  end

  @doc """
  Describes the rules for display, e.g.
  `"max_count: 1000, max_age: 20.days, status: succeeded"`. The status is left
  out when the rules apply to every finished status.
  """
  @spec describe(t()) :: String.t()
  def describe(%__MODULE__{} = retention) do
    [
      retention.max_count && "max_count: #{retention.max_count}",
      retention.max_age && "max_age: #{retention.max_age}",
      retention.statuses != @statuses && "status: #{Enum.join(retention.statuses, ", ")}"
    ]
    |> Enum.filter(& &1)
    |> Enum.join(", ")
  end

  defp require_a_limit(retention) do
    if Keyword.has_key?(retention, :max_count) or Keyword.has_key?(retention, :max_age),
      do: :ok,
      else: {:error, "runs retention requires max_count or max_age"}
  end

  defp validate_max_count(:error), do: :ok
  defp validate_max_count({:ok, max_count}) when is_integer(max_count) and max_count > 0, do: :ok

  defp validate_max_count({:ok, max_count}) do
    {:error, "runs retention max_count must be a positive integer, got: #{inspect(max_count)}"}
  end

  defp validate_max_age(:error), do: :ok

  defp validate_max_age({:ok, max_age}) do
    case max_age_seconds(max_age) do
      {:ok, _seconds} ->
        :ok

      :error ->
        {:error,
         "runs retention max_age must be <n>.<unit> with a positive n and a unit of " <>
           "minute(s), hour(s), day(s) or week(s), such as \"20.days\", got: #{inspect(max_age)}"}
    end
  end

  defp max_age_seconds(max_age) when is_binary(max_age) do
    with [count, unit] <- String.split(max_age, ".", parts: 2),
         {count, ""} when count > 0 <- Integer.parse(count),
         {:ok, unit_seconds} <- Map.fetch(@unit_seconds, unit) do
      {:ok, count * unit_seconds}
    else
      _invalid -> :error
    end
  end

  defp max_age_seconds(_max_age), do: :error

  defp validate_status(:error), do: :ok

  defp validate_status({:ok, status}) do
    statuses = List.wrap(status)

    if statuses != [] and Enum.all?(statuses, &(&1 in @statuses)),
      do: :ok,
      else:
        {:error,
         "runs retention status must be one of #{inspect(@statuses)} or a list of them, " <>
           "got: #{inspect(status)}"}
  end
end
