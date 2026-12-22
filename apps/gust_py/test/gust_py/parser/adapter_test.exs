defmodule GustPy.Parser.AdapterTest do
  use ExUnit.Case, async: false
  import Mox
  alias Gust.DAG.Definition
  alias GustPy.Parser.Adapter

  @file_path "/dags/enya.py"

  @valid_dag [
    %{
      "name" => "",
      "mod" => "Enya",
      "error" => %{},
      "messages" => [],
      "task_list" => ["hello", "world", "olam", "bye"],
      "stages" => [],
      "tasks" => %{
        "hello" => %{"downstream" => ["world", "olam"], "save" => true},
        "world" => %{"downstream" => ["bye"], "save" => false},
        "olam" => %{"downstream" => ["bye"], "save" => false},
        "bye" => %{"downstream" => [], "save" => false}
      },
      "file_path" => @file_path,
      "options" => %{"schedule" => nil, "on_finished_callback" => "done_running"}
    }
  ]

  @invalid_dag [
    %{
      "name" => "",
      "mod" => "",
      "error" => %{
        "file" => @file_path,
        "line" => 9,
        "description" => "expected an indented block after function definition on line 8"
      },
      "messages" => ["expected an indented block after function definition on line 8"],
      "task_list" => [],
      "stages" => [],
      "tasks" => %{},
      "file_path" => @file_path,
      "options" => %{"schedule" => nil}
    }
  ]

  setup :verify_on_exit!
  setup :set_mox_from_context

  describe "extension/0" do
    test "returns .py" do
      assert ".py" == Adapter.extension()
    end
  end

  describe "parse_file/1" do
    test "returns a parsed dag definition from executor output" do
      GustPy.ExecutorMock
      |> expect(:run, fn ["parse", "--file", @file_path] ->
        {Jason.encode!(@valid_dag), 0}
      end)

      assert {:ok, %Definition{} = dag_def} = Adapter.parse_file(@file_path)

      assert dag_def.name == "enya"
      assert dag_def.mod == "Enya"
      assert dag_def.adapter == :python
      assert dag_def.file_path == @file_path
      assert dag_def.options == [{:on_finished_callback, "done_running"}, {:schedule, nil}]
      assert dag_def.messages == []
      assert dag_def.error == %{}

      assert MapSet.new(Map.keys(dag_def.tasks)) ==
               MapSet.new(["hello", "world", "olam", "bye"])

      assert MapSet.new(dag_def.task_list) ==
               MapSet.new(["hello", "world", "olam", "bye"])

      assert Enum.map(dag_def.stages, &MapSet.new/1) == [
               MapSet.new(["hello"]),
               MapSet.new(["world", "olam"]),
               MapSet.new(["bye"])
             ]

      assert MapSet.equal?(
               dag_def.tasks["hello"].downstream,
               MapSet.new(["world", "olam"])
             )

      assert MapSet.equal?(dag_def.tasks["hello"].upstream, MapSet.new())
      assert dag_def.tasks["hello"].store_result == true

      assert MapSet.equal?(dag_def.tasks["world"].upstream, MapSet.new(["hello"]))
      assert MapSet.equal?(dag_def.tasks["olam"].upstream, MapSet.new(["hello"]))

      assert MapSet.equal?(
               dag_def.tasks["bye"].upstream,
               MapSet.new(["world", "olam"])
             )

      assert dag_def.tasks["world"].store_result == false
      assert dag_def.tasks["olam"].store_result == false
      assert dag_def.tasks["bye"].store_result == false
    end

    test "ignores unknown option keys from executor output" do
      dag =
        put_in(
          @valid_dag,
          [Access.at(0), "options"],
          %{
            "schedule" => nil,
            "on_finished_callback" => "done_running",
            "unexpected" => "value"
          }
        )

      GustPy.ExecutorMock
      |> expect(:run, fn ["parse", "--file", @file_path] ->
        {Jason.encode!(dag), 0}
      end)

      assert {:ok, %Definition{} = dag_def} = Adapter.parse_file(@file_path)
      assert dag_def.options == [{:on_finished_callback, "done_running"}, {:schedule, nil}]
    end

    test "parses runs retention from executor output" do
      Gust.ApplicationEnvHelpers.replace_env(:run_pruner, schedule: "@daily")
      expect_options(%{"schedule" => nil, "runs" => %{"retention" => %{"max_count" => 5000}}})

      assert {:ok, %Definition{} = dag_def} = Adapter.parse_file(@file_path)
      assert dag_def.options[:runs] == [retention: [max_count: 5000]]
      assert dag_def.messages == []
    end

    test "parses runs retention by age and status from executor output" do
      Gust.ApplicationEnvHelpers.replace_env(:run_pruner, schedule: "@daily")

      expect_options(%{
        "runs" => %{"retention" => %{"max_age" => "20.days", "status" => "succeeded"}}
      })

      assert {:ok, %Definition{} = dag_def} = Adapter.parse_file(@file_path)

      assert Enum.sort(dag_def.options[:runs][:retention]) == [
               max_age: "20.days",
               status: :succeeded
             ]

      assert dag_def.error == %{}
    end

    test "parses runs concurrency from executor output" do
      expect_options(%{"runs" => %{"concurrency" => "sequential"}})

      assert {:ok, %Definition{error: error} = dag_def} = Adapter.parse_file(@file_path)
      assert error == %{}
      assert dag_def.options[:runs] == [concurrency: :sequential]
    end

    test "warns about runs retention without a pruner schedule" do
      Gust.ApplicationEnvHelpers.replace_env(:run_pruner, [])
      expect_options(%{"runs" => %{"retention" => %{"max_count" => 5000}}})

      assert {:ok, %Definition{error: error, messages: [warning]}} =
               Adapter.parse_file(@file_path)

      assert error == %{}
      assert %{severity: :warning, file: @file_path, message: message} = warning
      assert message =~ "pruning is off"
    end

    test "ignores a null runs option" do
      expect_options(%{"schedule" => nil, "runs" => nil})

      assert {:ok, %Definition{} = dag_def} = Adapter.parse_file(@file_path)
      refute Keyword.has_key?(dag_def.options, :runs)
    end

    test "invalid runs options are a definition error" do
      expect_options(%{"runs" => %{"retention" => %{"max_cont" => 5000}}})

      assert {:ok, %Definition{options: [], error: %CompileError{description: description}}} =
               Adapter.parse_file(@file_path)

      assert description == "invalid DAG options: unknown key \"max_cont\" in runs"
    end

    test "a non-positive max_count is a definition error" do
      expect_options(%{"runs" => %{"retention" => %{"max_count" => -9}}})

      assert {:ok, %Definition{error: %CompileError{description: description}} = dag_def} =
               Adapter.parse_file(@file_path)

      assert description =~ "max_count must be a positive integer, got: -9"
      assert [%{severity: :error, message: ^description}] = dag_def.messages
    end

    test "an invalid schedule is a definition error" do
      expect_options(%{"schedule" => "bla"})

      assert {:ok, %Definition{error: %CompileError{description: description}}} =
               Adapter.parse_file(@file_path)

      assert description =~ "invalid schedule \"bla\""
    end

    test "returns parsing error when executor reports a parse error" do
      GustPy.ExecutorMock
      |> expect(:run, fn ["parse", "--file", @file_path] ->
        {Jason.encode!(@invalid_dag), 0}
      end)

      assert {:error,
              {[line: 9], "parsing error",
               "expected an indented block after function definition on line 8"}} =
               Adapter.parse_file(@file_path)
    end

    test "returns parsing error when executor reports an empty json" do
      GustPy.ExecutorMock
      |> expect(:run, fn ["parse", "--file", @file_path] ->
        []
      end)

      assert {:error, {[], "Not a GustPy file", ""}} = Adapter.parse_file(@file_path)
    end

    test "returns error when executor exits with non-zero status" do
      GustPy.ExecutorMock
      |> expect(:run, fn ["parse", "--file", @file_path] ->
        {"", 1}
      end)

      assert {:error, {[line: ""], "Parse file command failed, exit: 1", ""}} =
               Adapter.parse_file(@file_path)
    end

    test "returns an error when the uv executable is not found" do
      GustPy.ExecutorMock
      |> expect(:run, fn ["parse", "--file", @file_path] -> {:error, :uv_not_found} end)

      assert {:error, {[], message, ""}} = Adapter.parse_file(@file_path)
      assert message =~ "`uv` executable not found"
    end
  end

  defp expect_options(options) do
    dag = put_in(@valid_dag, [Access.at(0), "options"], options)

    expect(GustPy.ExecutorMock, :run, fn ["parse", "--file", @file_path] ->
      {Jason.encode!(dag), 0}
    end)
  end
end
