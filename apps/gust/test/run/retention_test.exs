defmodule Gust.Run.RetentionTest do
  use ExUnit.Case, async: true

  alias Gust.Run.Retention

  test "statuses/0 lists the finished statuses retention applies to" do
    assert [:succeeded, :failed] == Retention.statuses()
  end

  describe "new/1" do
    test "defaults to every finished status" do
      assert %Retention{max_count: 5, max_age: nil, statuses: [:succeeded, :failed]} ==
               Retention.new(max_count: 5)
    end

    test "keeps max_age and normalizes status to a unique list" do
      assert %Retention{max_age: "12.hours", statuses: [:failed]} =
               Retention.new(max_age: "12.hours", status: :failed)

      assert %Retention{statuses: [:failed, :succeeded]} =
               Retention.new(max_count: 1, status: [:failed, :succeeded, :failed])
    end
  end

  describe "cutoff/2" do
    test "is nil without max_age" do
      assert nil == Retention.cutoff(Retention.new(max_count: 1), DateTime.utc_now())
    end

    test "shifts now back by max_age" do
      now = ~U[2026-12-21 12:00:00Z]

      assert ~U[2026-12-01 12:00:00Z] == Retention.cutoff(Retention.new(max_age: "20.days"), now)
      assert ~U[2026-12-07 12:00:00Z] == Retention.cutoff(Retention.new(max_age: "2.weeks"), now)
    end

    test "accepts singular and plural units" do
      now = ~U[2026-12-21 12:00:00Z]

      for {max_age, cutoff} <- [
            {"30.minutes", ~U[2026-12-21 11:30:00Z]},
            {"1.minute", ~U[2026-12-21 11:59:00Z]},
            {"1.hour", ~U[2026-12-21 11:00:00Z]},
            {"12.hours", ~U[2026-12-21 00:00:00Z]},
            {"1.day", ~U[2026-12-20 12:00:00Z]},
            {"1.week", ~U[2026-12-14 12:00:00Z]}
          ] do
        assert cutoff == Retention.cutoff(Retention.new(max_age: max_age), now)
      end
    end
  end

  describe "describe/1" do
    test "lists the limits and leaves out the default statuses" do
      assert "max_count: 100" == Retention.describe(Retention.new(max_count: 100))

      assert "max_count: 100, max_age: 20.days" ==
               Retention.describe(Retention.new(max_count: 100, max_age: "20.days"))
    end

    test "shows the statuses when they're limited" do
      assert "max_age: 12.hours, status: succeeded" ==
               Retention.describe(Retention.new(max_age: "12.hours", status: :succeeded))
    end
  end
end
