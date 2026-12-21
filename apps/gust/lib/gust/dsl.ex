defmodule Gust.DSL do
  @moduledoc """
  The Gust DSL is how you turn a module into a DAG.  
  When you add `use Gust.DSL` to a module in the `dags/` folder, Gust automatically detects it and creates a DAG based on the file name.

  You can configure a schedule, define callbacks, and in the `dev` environment the code is automatically reloaded when files change.

  After enabling the DSL, use `task` and `task_action` definitions to declare the steps that
  should be executed.

  ## Example

      defmodule HelloWorld do
        # `schedule` and `on_finished_callback` are optional.
        use Gust.DSL, schedule: "* * * * *", on_finished_callback: :notify_something

        # Gust logs are stored and displayed through GustWeb via Logger.
        require Logger

        # Gust.Flows is used to query Dag, Run, and Task.
        alias Gust.Flows

        def notify_something(status, run) do
          dag = Flows.get_dag!(run.dag_id)
          message = "DAG: \#{dag.name}; completed with status: \#{status}"
          Logger.info(message)
        end

        def skip_first_task?(%{run_id: run_id}) do
          run = Flows.get_run!(run_id)
          Map.get(run.params, "skip_first_task", false)
        end

        task :first_task, downstream: [:second_task], save: true, skip_if: :skip_first_task? do
          greetings = "Hi from first_task"
          Logger.info(greetings)
          
          # You can get secrets created on the Web UI
          secret = Flows.get_secret_by_name("SUPER_SECRET")
          Logger.warning("I know your secret: \#{secret.value}")

          # The return value must be a map when `save` is true.
          %{result: greetings}
        end

        task :second_task, ctx: %{run_id: run_id} do

          # Getting "first_task"'s result
          task = Flows.get_task_by_name_run("first_task", run_id)

          Logger.info(task.result)
        end

        task :validate_input, ctx: %{params: params} do
          if params == %{} do
            raise Gust.DAG.NonRecError, "input is required"
          end
        end
      end

  ## Parameters

    * `schedule` - A valid cron expression string.
    * `on_finished_callback` - The name of the function to be called.
    * `runs` - Run-level settings:
      * `retention: [max_count: n, max_age: "20.days", status: :succeeded]`
        deletes finished runs, with their tasks and logs, beyond the `n` most
        recent or that finished longer ago than `max_age` (`"<n>.<unit>"`,
        with minutes, hours, days or weeks). `status` limits retention to `:succeeded` or `:failed` runs
        (default both); set `max_count`, `max_age` or both. Unfinished runs are
        never deleted. Pruning only happens when
        `config :gust, :run_pruner, schedule: "..."` is set. See
        `Gust.Run.Retention` and `Gust.Run.Pruner`.
      * `concurrency: :sequential` runs the DAG's runs one at a time, oldest
        first: a queued run starts only after the active one (`:starting`,
        `:running` or `:waiting`) succeeds or fails. Every trigger (cron,
        manual, restart) waits in the same queue. The default, `:parallel`,
        lets runs overlap.

          use Gust.DSL,
            schedule: "* * * * *",
            runs: [concurrency: :sequential, retention: [max_count: 5_000]]

  ## Non-recoverable task errors

  Ordinary exceptions follow Gust's retry behavior. When retrying cannot succeed, raise
  `Gust.DAG.NonRecError` from the task:

      task :validate_order, ctx: %{params: params} do
        if is_nil(params["order_id"]) do
          raise Gust.DAG.NonRecError, "order_id is required"
        end

        :ok
      end

  Gust marks the task and run as failed without scheduling another attempt. The exception
  message and stacktrace are persisted and displayed on the dashboard like other task errors.
  """

  @task_opts [:downstream, :store_result, :ctx, :skip_if, :map_over, :wait_for]

  defmacro __using__(dag_options) do
    quote do
      import unquote(__MODULE__),
        only: [task: 2, task: 3, task_action: 2, task_action: 3, task_action: 4]

      Module.register_attribute(__MODULE__, :dag_tasks, accumulate: true)

      def __dag_options__, do: unquote(dag_options)

      @before_compile unquote(__MODULE__)
    end
  end

  defmacro __before_compile__(_env) do
    quote do
      def __dag_tasks__, do: @dag_tasks
    end
  end

  @doc """
  Defines a task in the DAG.

  ## Parameters

    * `name` — The name of the task (atom).
    * `opts_and_ctx` — A keyword list of options and an optional context pattern.
    * `block` — The code block executed when the task runs.

  ## Task Options

    * `:downstream` — A list of task names (atoms) to run after this task completes.
    * `:save` — When true, the task's return value will be persisted.
        * Note: If enabled, the return value **must be a map**.
    * `:ctx` — A pattern that will be matched against the context passed to the task.
        * Defaults to: `%{run_id: run_id}`.
    * `:skip_if` — The name of a function in the DAG module that receives the task context
      and returns a boolean. When it returns `true`, the task body is not executed and the
      task is marked as `:skipped`. If an upstream task is skipped, dependent tasks are also
      skipped.
    * `:map_over` — The name of an upstream task whose saved list result will be used to
      start one parallel task instance per item. Gust persists the list under the
      `gust_task_items` key, and each item is passed as `ctx.params`. Map items are passed
      unchanged. Other values are wrapped as `%{"item" => value}`.
    * `:wait_for` — A durable external event key. When reached, the task and run are marked
      as `:waiting` until `Gust.DAG.TaskWaiter.resume/2` receives the matching key.

  ## Non-recoverable errors

  Raise `Gust.DAG.NonRecError` when a task failure is permanent and should not be retried:

      task :validate_input do
        raise Gust.DAG.NonRecError, "input is invalid"
      end

  ## Example

      task :my_task, ctx: %{run_id: run_id} do
        IO.inspect(run_id)
      end

      task :first, downstream: [:second] do
        :ok
      end

      task :persist_result, save: true do
        %{result: :ok}
      end

      task :process_item, map_over: :persist_items, ctx: %{params: %{"item" => item}} do
        IO.inspect(item)
      end

      task :await_payment, wait_for: "payment_received" do
        :ok
      end

      def skip_export?(%{run_id: run_id}) do
        run = Gust.Flows.get_run!(run_id)
        Map.get(run.params, "skip_export", false)
      end

      task :export, skip_if: :skip_export? do
        :ok
      end

  When using `save: true`, the return value **must** be a map so it can be merged into the overall DAG results.
  """
  defmacro task(name, opts_and_ctx, do: block) do
    {ctx_pattern, opts} = Keyword.pop(opts_and_ctx, :ctx)

    opts = use_old_opts(opts)

    validate_task_opts!(opts, __CALLER__)

    ctx_pattern = ctx_pattern || quote do: %{run_id: run_id}

    define_task(name, opts, ctx_pattern, block)
  end

  @doc """
  Defines a task that invokes a reusable action with static arguments.

      task_action :run_pod,
        {MyApp.Actions.RunPod, [namespace: "prod", image: "my-image:latest"]},
        save: true

  The argument expression is evaluated when the task runs, not while the DAG is compiled.
  """
  defmacro task_action(name, action_spec) do
    quote do
      task_action(unquote(name), unquote(action_spec), [])
    end
  end

  defmacro task_action(name, action_spec, opts) do
    {action_module, args} = parse_action_spec!(action_spec, __CALLER__)
    define_action_task(name, action_module, args, opts, nil, __CALLER__)
  end

  @doc """
  Defines a task that computes action arguments at execution time.

      task_action :run_pod, MyApp.Actions.RunPod, ctx: %{params: params}, save: true do
        [pod_name: "gust-\#{params["job_id"]}", image: params["image"]]
      end
  """
  defmacro task_action(name, action_module, opts, do: block) do
    define_action_task(name, action_module, quote(do: unquote(block)), opts, true, __CALLER__)
  end

  defp use_old_opts(opts) do
    opts
    |> rename_opt(:save, :store_result)
  end

  defp validate_task_opts!(opts, caller) do
    case Keyword.validate(opts, @task_opts) do
      {:ok, _} ->
        :ok

      {:error, keys} ->
        IO.warn(
          "unknown keys #{inspect(keys)} in #{inspect(opts)}, the allowed keys are: #{inspect(@task_opts)}"
        )

        raise CompileError,
          file: caller.file,
          line: caller.line,
          description: "cannot compile module #{inspect(caller.module)} (errors have been logged)"
    end
  end

  defp rename_opt(opts, old_key, new_key) do
    case Keyword.fetch(opts, old_key) do
      {:ok, value} ->
        opts
        |> Keyword.put_new(new_key, value)
        |> Keyword.delete(old_key)

      :error ->
        opts
    end
  end

  @doc """
  Defines a task in the DAG without options or explicit context matching.

  ## Parameters

    * `name` - The name of the task (atom).
    * `block` - The code block to execute for the task.

  ## Example

      task :simple_task do
        IO.puts "Hello"
      end
  """
  defmacro task(name, do: block) do
    define_task(name, [], nil, block)
  end

  defp define_action_task(name, action_module, args, opts, _dynamic?, caller) do
    validate_action_module!(action_module, caller)

    unless Keyword.keyword?(opts) do
      raise CompileError,
        file: caller.file,
        line: caller.line,
        description: "task_action options must be a keyword list"
    end

    {ctx_pattern, opts} = Keyword.pop(opts, :ctx)
    opts = use_old_opts(opts)
    validate_task_opts!(opts, caller)

    ctx_pattern = ctx_pattern || quote do: %{run_id: run_id}
    context_var = Macro.var(:task_context, nil)

    define_task(
      name,
      opts,
      ctx_pattern,
      quote do
        Gust.DSL.execute_action!(unquote(action_module), unquote(args), unquote(context_var))
      end,
      context_var
    )
  end

  defp define_task(name, opts, ctx_pattern, block, context_var \\ nil) do
    context_var = context_var || quote(do: ctx)

    context_match =
      if ctx_pattern, do: quote(do: unquote(ctx_pattern) = unquote(context_var)), else: nil

    quote do
      @dag_tasks {unquote(name), unquote(opts)}

      def unquote(name)(unquote(context_var)) do
        unquote(context_match)
        unquote(block)
      end
    end
  end

  defp parse_action_spec!({action_module, args}, _caller)
       when is_atom(action_module) or is_tuple(action_module),
       do: {action_module, args}

  defp parse_action_spec!(spec, caller) do
    raise CompileError,
      file: caller.file,
      line: caller.line,
      description:
        "invalid task_action declaration #{Macro.to_string(spec)}; expected {ActionModule, keyword_args}"
  end

  defp validate_action_module!(action_module, caller) do
    expanded_module = Macro.expand(action_module, caller)

    if is_atom(expanded_module) and Code.ensure_loaded?(expanded_module) and
         not function_exported?(expanded_module, :execute, 2) do
      raise CompileError,
        file: caller.file,
        line: caller.line,
        description: "task_action action #{inspect(expanded_module)} must implement execute/2"
    end
  end

  @doc false
  def execute_action!(action_module, args, context) do
    valid_action? =
      is_atom(action_module) and
        Code.ensure_loaded?(action_module) and
        function_exported?(action_module, :execute, 2)

    unless valid_action? do
      raise ArgumentError,
            "task_action action #{inspect(action_module)} must implement execute/2"
    end

    unless Keyword.keyword?(args) do
      raise ArgumentError,
            "task_action arguments must resolve to a keyword list, got: #{inspect(args)}"
    end

    action_module.execute(args, context)
  end
end
