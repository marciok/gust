defmodule Gust.DAG.ScheduleTest do
  use ExUnit.Case, async: true

  alias Gust.DAG.Schedule

  describe "describe/1" do
    test "describes the common shapes" do
      for {schedule, description} <- [
            {"* * * * *", "Every minute"},
            {"*/15 * * * *", "Every 15 minutes"},
            {"0 * * * *", "Every hour"},
            {"30 * * * *", "Every hour at minute 30"},
            {"0,30 * * * *", "Every hour at minutes 0 and 30"},
            {"0 */6 * * *", "Every 6 hours"},
            {"5 */2 * * *", "Every 2 hours at minute 5"},
            {"30 9 * * *", "Every day at 09:30"},
            {"@daily", "Every day at 00:00"},
            {"0 9,17 * * 1-5", "At 09:00 and 17:00, Monday through Friday"},
            {"0 0 * * 1,3,5", "At 00:00, on Monday, Wednesday and Friday"},
            {"@weekly", "At 00:00, on Sunday"},
            {"@monthly", "At 00:00, on day 1 of the month"},
            {"0 0 1,15 * *", "At 00:00, on days 1 and 15 of the month"},
            {"@yearly", "At 00:00, on day 1 of the month, in January"},
            {"*/5 * * 6,7 *", "Every 5 minutes, in June and July"},
            {"@reboot", "At startup"}
          ] do
        assert Schedule.describe(schedule) == description, schedule
      end
    end

    test "returns nil for shapes it doesn't cover and invalid expressions" do
      for schedule <- [
            "0 9-17 * * *",
            "*/5 9 * * *",
            "1-5 * * * *",
            "0 0 1 * 1",
            "0 0 */2 * *",
            "0 0 * 1-6 *",
            "0 0 * * */2",
            "0 0 1 1 * 2030",
            "not a cron"
          ] do
        assert Schedule.describe(schedule) == nil, schedule
      end
    end
  end

  describe "next_run/2" do
    test "returns the next run after now" do
      now = ~N[2026-12-18 10:07:30]

      assert Schedule.next_run("* * * * *", now) == ~N[2026-12-18 10:08:00]
      assert Schedule.next_run("@daily", now) == ~N[2026-12-19 00:00:00]
    end

    test "defaults now to the current time" do
      assert NaiveDateTime.compare(Schedule.next_run("* * * * *"), NaiveDateTime.utc_now()) ==
               :gt
    end

    test "returns nil for @reboot and invalid expressions" do
      assert Schedule.next_run("@reboot") == nil
      assert Schedule.next_run("not a cron") == nil
    end
  end
end
