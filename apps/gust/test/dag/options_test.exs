defmodule DAG.OptionsTest do
  use ExUnit.Case, async: false
  import Gust.ApplicationEnvHelpers
  alias Gust.DAG.Definition
  alias Gust.DAG.Options
  alias Gust.Run.Retention

  describe "validate/1" do
    test "accepts the known options" do
      options = [
        schedule: "* * * * *",
        on_finished_callback: :done,
        runs: [retention: [max_count: 10]]
      ]

      assert {:ok, ^options} = Options.validate(options)
    end

    test "accepts runs without retention" do
      assert {:ok, [runs: []]} == Options.validate(runs: [])
    end

    test "rejects unknown keys" do
      assert {:error,
              "unknown keys [:foo] in [foo: 1], the allowed keys are: [:schedule, :on_finished_callback, :runs]"} ==
               Options.validate(foo: 1)
    end

    test "rejects options that are not a keyword list" do
      assert {:error, "DAG options must be a keyword list, got: \"nope\""} ==
               Options.validate("nope")
    end

    test "accepts crontab schedules and a nil schedule" do
      for schedule <- ["* * * * *", "@daily", nil] do
        assert {:ok, _options} = Options.validate(schedule: schedule)
      end
    end

    test "rejects an invalid schedule" do
      assert {:error, "invalid schedule \"bla\": " <> _reason} = Options.validate(schedule: "bla")
    end

    test "rejects a schedule that is not a string" do
      assert {:error, "schedule must be a crontab expression string, got: 5"} ==
               Options.validate(schedule: 5)
    end

    test "rejects an on_finished_callback that is not a function name" do
      assert {:error, "on_finished_callback must be a function name, got: 5"} ==
               Options.validate(on_finished_callback: 5)
    end

    test "rejects runs that is not a keyword list" do
      assert {:error, "runs must be a keyword list, got: :sequential"} ==
               Options.validate(runs: :sequential)
    end

    test "accepts runs concurrency modes" do
      for mode <- [:parallel, :sequential] do
        assert {:ok, _options} = Options.validate(runs: [concurrency: mode])
      end
    end

    test "rejects an unknown runs concurrency mode" do
      assert {:error,
              "runs concurrency must be one of [:parallel, :sequential], got: :overlapping"} ==
               Options.validate(runs: [concurrency: :overlapping])
    end

    test "rejects unknown runs keys" do
      assert {:error,
              "unknown keys [:foo] in runs [foo: true], the allowed keys are: [:retention, :concurrency]"} ==
               Options.validate(runs: [foo: true])
    end

    test "rejects retention that is not a keyword list" do
      assert {:error, "runs retention must be a keyword list, got: :keep_forever"} ==
               Options.validate(runs: [retention: :keep_forever])
    end

    test "requires max_count or max_age in retention" do
      assert {:error, "runs retention requires max_count or max_age"} ==
               Options.validate(runs: [retention: []])

      assert {:error, "runs retention requires max_count or max_age"} ==
               Options.validate(runs: [retention: [status: :failed]])
    end

    test "accepts max_age, status and both limits together" do
      for retention <- [
            [max_age: "20.days"],
            [max_age: "12.hours", status: :succeeded],
            [max_count: 10, max_age: "2.weeks", status: [:succeeded, :failed]]
          ] do
        assert {:ok, _options} = Options.validate(runs: [retention: retention])
      end
    end

    test "rejects a max_age that isn't <n>.<unit>" do
      for max_age <- ["P20D", "0.days", "-1.days", "20.months", "20 days", "1.5.days", 20, nil] do
        assert {:error, "runs retention max_age must be <n>.<unit>" <> _rest} =
                 Options.validate(runs: [retention: [max_age: max_age]])
      end
    end

    test "rejects an unknown or empty status" do
      for status <- [:running, [:succeeded, :running], [], "succeeded"] do
        assert {:error, "runs retention status must be one of [:succeeded, :failed]" <> _rest} =
                 Options.validate(runs: [retention: [max_count: 1, status: status]])
      end
    end

    test "rejects a non-integer max_count" do
      assert {:error, "runs retention max_count must be a positive integer, got: \"10\""} ==
               Options.validate(runs: [retention: [max_count: "10"]])
    end
  end

  describe "from_json/1" do
    test "converts known keys and ignores unknown top-level keys" do
      json = %{
        "schedule" => nil,
        "on_finished_callback" => "done",
        "runs" => %{"retention" => %{"max_count" => 10}},
        "unexpected" => "value"
      }

      assert {:ok,
              [
                on_finished_callback: "done",
                schedule: nil,
                runs: [retention: [max_count: 10]]
              ]} == Options.from_json(json)
    end

    test "converts options without runs" do
      assert {:ok, [schedule: "* * * * *"]} == Options.from_json(%{"schedule" => "* * * * *"})
    end

    test "converts runs concurrency modes" do
      assert {:ok, [runs: [concurrency: :sequential]]} ==
               Options.from_json(%{"runs" => %{"concurrency" => "sequential"}})
    end

    test "rejects an unknown runs concurrency mode" do
      assert {:error, "runs concurrency must be one of [:parallel, :sequential], got: \"nope\""} ==
               Options.from_json(%{"runs" => %{"concurrency" => "nope"}})
    end

    test "rejects runs that is not a dict" do
      assert {:error, "runs must be a keyword list, got: \"sequential\""} ==
               Options.from_json(%{"runs" => "sequential"})
    end

    test "drops a null runs option" do
      assert {:ok, [schedule: nil]} == Options.from_json(%{"schedule" => nil, "runs" => nil})
    end

    test "rejects unknown runs keys" do
      assert {:error, "unknown key \"max_active\" in runs"} ==
               Options.from_json(%{"runs" => %{"max_active" => 1}})
    end

    test "converts retention max_age and statuses" do
      json = %{
        "runs" => %{
          "retention" => %{"max_age" => "20.days", "status" => ["succeeded", "failed"]}
        }
      }

      assert {:ok, [runs: [retention: retention]]} = Options.from_json(json)
      assert Enum.sort(retention) == [max_age: "20.days", status: [:succeeded, :failed]]

      assert {:ok, [runs: [retention: retention]]} =
               Options.from_json(%{
                 "runs" => %{"retention" => %{"max_count" => 5, "status" => "failed"}}
               })

      assert retention[:status] == :failed
    end

    test "rejects an unknown retention status from JSON without creating atoms" do
      assert {:error, "runs retention status must be one of [:succeeded, :failed]" <> _rest} =
               Options.from_json(%{
                 "runs" => %{"retention" => %{"max_count" => 5, "status" => "nope_status"}}
               })
    end

    test "validates the converted options" do
      assert {:error, "runs retention max_count must be a positive integer, got: 0"} ==
               Options.from_json(%{"runs" => %{"retention" => %{"max_count" => 0}}})
    end
  end

  describe "definition_error/2" do
    test "builds a compile error and a matching error message" do
      assert {%CompileError{file: "/dags/a.ex", description: "invalid DAG options: bad"},
              [%{message: "invalid DAG options: bad", severity: :error, file: "/dags/a.ex"}]} =
               Options.definition_error("/dags/a.ex", "bad")
    end
  end

  describe "warnings/2" do
    test "warns about a retention without a pruner schedule" do
      replace_env(:run_pruner, [])

      assert [%{message: message, severity: :warning, file: "/dags/a.ex"}] =
               Options.warnings([runs: [retention: [max_count: 10]]], "/dags/a.ex")

      assert message =~ "pruning is off"
      assert message =~ ":run_pruner"
    end

    test "warns about a retention with an invalid pruner schedule" do
      replace_env(:run_pruner, schedule: "nope")

      assert [%{severity: :warning}] =
               Options.warnings([runs: [retention: [max_count: 10]]], "/dags/a.ex")
    end

    test "doesn't warn when the pruner schedule is set" do
      replace_env(:run_pruner, schedule: "@daily")

      assert [] == Options.warnings([runs: [retention: [max_count: 10]]], "/dags/a.ex")
    end

    test "doesn't warn without a retention" do
      replace_env(:run_pruner, [])

      assert [] == Options.warnings([schedule: "* * * * *"], "/dags/a.ex")
    end
  end

  describe "concurrency/1" do
    test "defaults to parallel" do
      assert :parallel == Options.concurrency(%Definition{options: []})
      assert :parallel == Options.concurrency(%Definition{options: [runs: []]})
    end

    test "returns the configured mode" do
      dag_def = %Definition{options: [runs: [concurrency: :sequential]]}
      assert :sequential == Options.concurrency(dag_def)
    end
  end

  describe "defined/1" do
    test "is empty when the dag sets no option" do
      assert [] == Options.defined(%Definition{options: []})
      assert [] == Options.defined(%Definition{options: [runs: []]})
    end

    test "returns only the options the dag sets, in order" do
      dag_def = %Definition{
        options: [runs: [concurrency: :sequential], on_finished_callback: "done"]
      }

      assert [on_finished_callback: "done", concurrency: :sequential] == Options.defined(dag_def)
    end

    test "returns every option when all are set" do
      dag_def = %Definition{
        options: [
          schedule: "@daily",
          on_finished_callback: :done,
          runs: [retention: [max_count: 3], concurrency: :parallel]
        ]
      }

      assert [
               schedule: "@daily",
               on_finished_callback: :done,
               retention: %Retention{max_count: 3, statuses: [:succeeded, :failed]},
               concurrency: :parallel
             ] == Options.defined(dag_def)
    end
  end

  describe "retention/1" do
    test "returns the retention rules" do
      dag_def = %Definition{
        options: [runs: [retention: [max_count: 10, max_age: "20.days", status: :succeeded]]]
      }

      assert %Retention{max_count: 10, max_age: "20.days", statuses: [:succeeded]} ==
               Options.retention(dag_def)
    end

    test "returns nil without retention" do
      assert nil == Options.retention(%Definition{options: [schedule: "* * * * *"]})
      assert nil == Options.retention(%Definition{options: [runs: []]})
    end
  end
end
