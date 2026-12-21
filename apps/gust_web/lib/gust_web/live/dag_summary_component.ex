defmodule GustWeb.DagSummaryComponent do
  @moduledoc """
  Summary card of a DAG: state toggle, options, recent runs and the Trigger
  button.

  Trigger is a dropdown: "Now" triggers a run with no params, "Include params"
  opens a modal where the params are given as a JSON object (empty means no
  params). Either way the component sends `{:trigger_run, dag_id, params}` to
  its LiveView, which creates and dispatches the run.

  The dropdown keeps its client-side `open` attribute across re-renders, so
  live run updates don't close it.
  """
  use GustWeb, :live_component
  alias Gust.DAG.Options
  alias Gust.DAG.Run.Trigger
  alias Gust.DAG.Schedule
  alias Gust.Flows
  alias Gust.Run.Retention

  @option_labels %{
    schedule: "Schedule",
    on_finished_callback: "On finished callback",
    retention: "Retention",
    concurrency: "Concurrency"
  }

  @option_ids %{
    schedule: "schedule",
    on_finished_callback: "callback",
    retention: "retention",
    concurrency: "concurrency"
  }

  @impl true
  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign(:show_run_history?, Map.has_key?(assigns, :recent_runs))
     |> assign(:options, option_rows(assigns.dag_def))
     |> assign_new(:recent_runs, fn -> [] end)
     |> assign_new(:trigger_open?, fn -> false end)
     |> assign_new(:trigger_form, fn -> trigger_form(%{}) end)}
  end

  @impl true
  def handle_event("trigger_now", _params, socket) do
    send(self(), {:trigger_run, socket.assigns.dag.id, %{}})
    {:noreply, socket}
  end

  @impl true
  def handle_event("open_trigger", _params, socket) do
    {:noreply, socket |> assign(:trigger_open?, true) |> assign(:trigger_form, trigger_form(%{}))}
  end

  @impl true
  def handle_event("close_trigger", _params, socket) do
    {:noreply, assign(socket, :trigger_open?, false)}
  end

  @impl true
  def handle_event("validate_trigger", %{"trigger" => trigger_params}, socket) do
    {:noreply, assign(socket, :trigger_form, trigger_form(trigger_params))}
  end

  @impl true
  def handle_event("submit_trigger", %{"trigger" => trigger_params}, socket) do
    case parse_params(trigger_params["params"]) do
      {:ok, params} ->
        send(self(), {:trigger_run, socket.assigns.dag.id, params})
        {:noreply, assign(socket, :trigger_open?, false)}

      {:error, _message} ->
        {:noreply, assign(socket, :trigger_form, trigger_form(trigger_params))}
    end
  end

  @impl true
  def handle_event("toggle_enabled", %{"id" => dag_id}, socket) do
    {:ok, dag} = Flows.get_dag!(dag_id) |> Flows.toggle_enabled()

    if dag.enabled do
      Trigger.dispatch_all_runs(dag.id)
    end

    {:noreply, socket |> assign(:dag, dag)}
  end

  defp close_trigger_menu(id), do: JS.remove_attribute("open", to: "#trigger-menu-#{id}")

  defp trigger_form(trigger_params) do
    errors =
      case parse_params(trigger_params["params"]) do
        {:ok, _params} -> []
        {:error, message} -> [params: {message, []}]
      end

    to_form(trigger_params, as: :trigger, errors: errors)
  end

  defp parse_params(nil), do: {:ok, %{}}

  defp parse_params(json) do
    case String.trim(json) do
      "" -> {:ok, %{}}
      trimmed -> decode_params(trimmed)
    end
  end

  defp decode_params(json) do
    case Jason.decode(json) do
      {:ok, params} when is_map(params) -> {:ok, params}
      {:ok, _other} -> {:error, "must be a JSON object, like {\"key\": \"value\"}"}
      {:error, _error} -> {:error, "is not valid JSON"}
    end
  end

  defp option_rows(dag_def) do
    for {key, value} <- Options.defined(dag_def) do
      %{id: @option_ids[key], label: @option_labels[key]}
      |> Map.merge(format_option(key, value))
    end
  end

  defp format_option(:schedule, schedule) do
    description = Schedule.describe(schedule)
    next_run = Schedule.next_run(schedule)

    hint =
      [description && schedule, next_run && "Next: #{strftime(next_run)}"]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" | ")

    %{value: description || schedule, hint: hint}
  end

  defp format_option(:retention, retention),
    do: %{value: Retention.describe(retention), hint: ""}

  defp format_option(_key, value), do: %{value: to_string(value), hint: ""}

  defp format_error(%CompileError{file: _file, description: description, line: _line}),
    do: description

  defp format_error(error) when is_exception(error), do: Exception.message(error)

  @impl true
  def render(assigns) do
    ~H"""
    <div class="dag-card mb-4">
      <div :if={map_size(@dag_def.error) > 0} class="dag-card__notice">
        <div class="alert alert-error shadow-sm dag-card__alert" role="alert">
          <span id={"dag-error-#{@id}"}>
            <strong>{format_error(@dag_def.error)}</strong>
          </span>
        </div>
      </div>

      <div :if={length(@dag_def.messages) > 0} class="dag-card__notice">
        <div class="bg-warning text-warning-content rounded-lg p-4 shadow-sm space-y-2 dag-card__alert">
          <h2 class="text-md font-semibold">Warnings</h2>
          <ul class="list-disc list-inside text-sm">
            <%= for message <- @dag_def.messages do %>
              <li>{message.message}</li>
            <% end %>
          </ul>
        </div>
      </div>

      <section class="dag-card__header">
        <div class="dag-card__toggle-row">
          <span class={[
            "dag-card__state",
            @dag.enabled && "bg-success text-success-content",
            !@dag.enabled && "bg-base-300 text-base-content/75"
          ]}>
            {if(@dag.enabled, do: "Enabled", else: "Paused")}
          </span>

          <label class="cursor-pointer label dag-card__toggle">
            <input
              type="checkbox"
              name={"dag-enabling-toggle-#{@dag.id}"}
              checked={@dag.enabled}
              phx-click="toggle_enabled"
              phx-value-id={@dag.id}
              phx-target={@myself}
              class="toggle toggle-success"
            />
          </label>
        </div>
        <div class="dag-card__title-row">
          <h2 class="dag-card__title">
            <.link navigate={~g"/dags/#{@dag.name}/dashboard"}>{@dag.name}</.link>
          </h2>

          <div class="dag-card__actions">
            <button
              :if={map_size(@dag_def.error) > 0}
              disabled
              id={"trigger-dag-run-#{@id}"}
              type="button"
              class="btn btn-primary"
            >
              Trigger
            </button>
            <details
              :if={map_size(@dag_def.error) == 0}
              id={"trigger-menu-#{@id}"}
              class="dropdown md:dropdown-end"
              phx-mounted={JS.ignore_attributes(["open"])}
              phx-click-away={close_trigger_menu(@id)}
            >
              <summary id={"trigger-dag-run-#{@id}"} class="btn btn-primary">
                Trigger <.icon name="hero-chevron-down" class="h-4 w-4" />
              </summary>
              <ul class="menu dropdown-content bg-base-100 rounded-box z-10 w-48 p-2 shadow-sm">
                <li>
                  <button
                    id={"trigger-now-#{@id}"}
                    type="button"
                    phx-click={close_trigger_menu(@id) |> JS.push("trigger_now", target: @myself)}
                  >
                    <.icon name="hero-play" class="h-4 w-4" /> Now
                  </button>
                </li>
                <li>
                  <button
                    id={"trigger-with-params-#{@id}"}
                    type="button"
                    phx-click={close_trigger_menu(@id) |> JS.push("open_trigger", target: @myself)}
                  >
                    <.icon name="hero-code-bracket" class="h-4 w-4" /> Include params
                  </button>
                </li>
              </ul>
            </details>
          </div>
        </div>
      </section>

      <dialog
        id={"trigger-modal-#{@id}"}
        class={["modal", @trigger_open? && "modal-open"]}
        aria-labelledby={"trigger-modal-title-#{@id}"}
        phx-window-keydown={@trigger_open? && "close_trigger"}
        phx-key="escape"
        phx-target={@myself}
      >
        <div :if={@trigger_open?} class="modal-box max-w-lg">
          <div class="flex items-start justify-between gap-2">
            <div class="flex flex-col gap-1">
              <h3
                id={"trigger-modal-title-#{@id}"}
                class="flex items-center gap-2 text-lg font-semibold"
              >
                <.icon name="hero-play" class="h-5 w-5 text-base-content/60" /> Trigger run
              </h3>
              <span class="text-sm text-base-content/70 break-all">{@dag.name}</span>
            </div>
            <button
              id={"trigger-close-#{@id}"}
              type="button"
              class="btn btn-sm btn-ghost"
              phx-click="close_trigger"
              phx-target={@myself}
              aria-label="Close"
            >
              <.icon name="hero-x-mark" class="h-4 w-4" />
            </button>
          </div>

          <.form
            for={@trigger_form}
            id={"trigger-form-#{@id}"}
            phx-change="validate_trigger"
            phx-submit="submit_trigger"
            phx-target={@myself}
            class="mt-4"
          >
            <.input
              field={@trigger_form[:params]}
              id={"trigger-params-#{@id}"}
              type="textarea"
              label="Params"
              placeholder="JSON format"
              rows="6"
              class="w-full textarea font-mono text-sm"
              phx-debounce="300"
            />
            <p class="text-xs text-base-content/60">
              Optional. Leave empty to trigger without params.
            </p>
            <div class="modal-action">
              <button
                id={"trigger-cancel-#{@id}"}
                type="button"
                class="btn btn-ghost"
                phx-click="close_trigger"
                phx-target={@myself}
              >
                Cancel
              </button>
              <button id={"trigger-submit-#{@id}"} type="submit" class="btn btn-primary">
                <.icon name="hero-play" class="h-4 w-4" /> Trigger
              </button>
            </div>
          </.form>
        </div>
        <div class="modal-backdrop" phx-click="close_trigger" phx-target={@myself}></div>
      </dialog>

      <section
        :if={@show_run_history?}
        id={"dag-run-history-#{@dag.id}"}
        class="dag-card__run-history"
        aria-label={"Last #{length(@recent_runs)} runs for #{@dag.name}"}
      >
        <div class="dag-card__run-history-line">
          <.link
            :for={run <- @recent_runs}
            id={"dag-#{@dag.id}-run-#{run.id}"}
            navigate={~g"/dags/#{@dag.name}/dashboard?run_id=#{run.id}"}
            class={["dag-card__run-history-segment", "status-#{run.status}"]}
            title={"Run #{run.id}: #{run.status}"}
            aria-label={"Run #{run.id}: #{run.status}"}
          >
            <span class="sr-only">Run {run.id}: {run.status}</span>
          </.link>
        </div>
      </section>

      <section :if={@options != []} class="dag-card__meta">
        <div :for={option <- @options} id={"dag-#{option.id}-#{@id}"} class="dag-card__meta-item">
          <div class="dag-card__meta-label">{option.label}</div>
          <div class="dag-card__meta-value">{option.value}</div>
          <div
            :if={option.hint != ""}
            id={"dag-#{option.id}-hint-#{@id}"}
            class="dag-card__meta-hint"
          >
            {option.hint}
          </div>
        </div>
      </section>
    </div>
    """
  end
end
