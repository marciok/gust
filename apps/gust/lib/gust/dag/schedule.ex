defmodule Gust.DAG.Schedule do
  @moduledoc """
  Describes a DAG `schedule` crontab expression in words and computes its
  next run time.

  `describe/1` covers the common shapes: every minute, every N minutes, every
  hour or every N hours at a minute, fixed times of day, and the `@` macros,
  limited by weekdays, days of the month or months. It returns `nil` for any
  other expression, so callers can show the raw expression instead.

  Times are in UTC, like the cron scheduler.
  """

  alias Crontab.CronExpression
  alias Crontab.CronExpression.Parser, as: CronParser
  alias Crontab.Scheduler, as: CronScheduler

  @weekdays %{
    0 => "Sunday",
    1 => "Monday",
    2 => "Tuesday",
    3 => "Wednesday",
    4 => "Thursday",
    5 => "Friday",
    6 => "Saturday",
    7 => "Sunday"
  }

  @months %{
    1 => "January",
    2 => "February",
    3 => "March",
    4 => "April",
    5 => "May",
    6 => "June",
    7 => "July",
    8 => "August",
    9 => "September",
    10 => "October",
    11 => "November",
    12 => "December"
  }

  @doc """
  Describes a crontab expression in words, e.g. `"*/5 * * * *"` is
  `"Every 5 minutes"`. Returns `nil` when the expression is invalid or isn't
  a shape it covers.
  """
  @spec describe(String.t()) :: String.t() | nil
  def describe(schedule) do
    case CronParser.parse(schedule) do
      {:ok, %CronExpression{reboot: true}} -> "At startup"
      {:ok, %CronExpression{year: [:*]} = cron} -> describe_cron(cron)
      _other -> nil
    end
  end

  @doc """
  Returns the next time, after `now`, a crontab expression runs, or `nil`
  when it's invalid or has no next run, like `@reboot`.
  """
  @spec next_run(String.t(), NaiveDateTime.t()) :: NaiveDateTime.t() | nil
  def next_run(schedule, now \\ NaiveDateTime.utc_now()) do
    with {:ok, %CronExpression{reboot: false} = cron} <- CronParser.parse(schedule),
         {:ok, next} <- CronScheduler.get_next_run_date(cron, now) do
      next
    else
      _other -> nil
    end
  end

  defp describe_cron(cron) do
    with {:ok, time} <- time_phrase(cron.minute, cron.hour),
         {:ok, days} <- day_phrases(cron) do
      join_phrases(time, days)
    else
      :error -> nil
    end
  end

  defp join_phrases({:time_of_day, times}, []), do: "Every day at #{times}"
  defp join_phrases({:time_of_day, times}, days), do: Enum.join(["At #{times}" | days], ", ")
  defp join_phrases({:interval, phrase}, days), do: Enum.join([phrase | days], ", ")

  defp time_phrase([:*], [:*]), do: {:ok, {:interval, "Every minute"}}

  defp time_phrase([{:/, :*, step}], [:*]), do: {:ok, {:interval, "Every #{step} minutes"}}

  defp time_phrase([0], [:*]), do: {:ok, {:interval, "Every hour"}}

  defp time_phrase(minutes, [:*]) do
    with {:ok, minutes} <- integers(minutes) do
      {:ok, {:interval, "Every hour at #{minutes_label(minutes)} #{join_words(minutes)}"}}
    end
  end

  defp time_phrase([0], [{:/, :*, step}]), do: {:ok, {:interval, "Every #{step} hours"}}

  defp time_phrase([minute], [{:/, :*, step}]) when is_integer(minute),
    do: {:ok, {:interval, "Every #{step} hours at minute #{minute}"}}

  defp time_phrase(minutes, hours) do
    with {:ok, minutes} <- integers(minutes),
         {:ok, hours} <- integers(hours) do
      times = for hour <- hours, minute <- minutes, do: clock(hour, minute)
      {:ok, {:time_of_day, join_words(times)}}
    end
  end

  defp minutes_label([_minute]), do: "minute"
  defp minutes_label(_minutes), do: "minutes"

  defp day_phrases(%CronExpression{day: day, weekday: weekday})
       when day != [:*] and weekday != [:*],
       do: :error

  defp day_phrases(cron) do
    with {:ok, weekday} <- weekday_phrase(cron.weekday),
         {:ok, day} <- names_phrase(cron.day, &day_phrase/1),
         {:ok, month} <- names_phrase(cron.month, &month_phrase/1) do
      {:ok, Enum.reject([weekday, day, month], &is_nil/1)}
    end
  end

  defp day_phrase([day]), do: "on day #{day} of the month"
  defp day_phrase(days), do: "on days #{join_words(days)} of the month"

  defp month_phrase(months), do: "in #{join_words(Enum.map(months, &@months[&1]))}"

  defp weekday_phrase([{:-, first, last}]),
    do: {:ok, "#{@weekdays[first]} through #{@weekdays[last]}"}

  defp weekday_phrase(weekdays),
    do: names_phrase(weekdays, &"on #{join_words(Enum.map(&1, fn day -> @weekdays[day] end))}")

  defp names_phrase([:*], _phrase), do: {:ok, nil}

  defp names_phrase(values, phrase) do
    with {:ok, values} <- integers(values), do: {:ok, phrase.(values)}
  end

  defp integers(values) do
    if Enum.all?(values, &is_integer/1), do: {:ok, values}, else: :error
  end

  defp clock(hour, minute) do
    String.pad_leading("#{hour}", 2, "0") <> ":" <> String.pad_leading("#{minute}", 2, "0")
  end

  defp join_words([word]), do: to_string(word)

  defp join_words(words) do
    {init, [last]} = Enum.split(words, -1)
    Enum.join(init, ", ") <> " and #{last}"
  end
end
