defmodule GustWeb.DagLive.Dashboard.ActionsModal do
  @moduledoc """
  The dashboard's actions modal for the selected task, mapped group or run:
  restart and cancel, plus the health check of `GustWeb.HealthCheckComponent`.

  The modal is always rendered while an item is selected and is shown and
  hidden on the client, so opening it needs no round trip. Every button
  closes it before sending its event.
  """

  use GustWeb, :html

  alias Gust.DAG.TaskStatus
  alias Gust.Flows.Task
  alias GustWeb.DagLive.Dashboard.MappedTasks
  alias GustWeb.HealthCheckComponent

  @modal "#actions-modal"

  @doc "The button that opens the modal."
  def button(assigns) do
    ~H"""
    <button id="actions" type="button" phx-click={show()} class="btn btn-primary">
      Actions
    </button>
    """
  end

  attr :item, :any, required: true, doc: "the selected task, mapped tasks or run"
  attr :item_name, :string, required: true
  attr :item_status, :atom, default: nil
  attr :selected_task_ids, :list, required: true
  attr :show_restart_all, :boolean, required: true

  @doc "The modal with the actions for the selected item."
  def modal(assigns) do
    ~H"""
    <dialog
      id="actions-modal"
      class="modal"
      aria-labelledby="actions-modal-title"
      phx-window-keydown={hide()}
      phx-key="escape"
    >
      <div class="modal-box max-w-md">
        <div class="flex items-start justify-between gap-2">
          <div class="flex flex-col gap-1">
            <h3 id="actions-modal-title" class="flex items-center gap-2 text-lg font-semibold">
              <.icon name="hero-bolt" class="h-5 w-5 text-base-content/60" /> Actions
            </h3>
            <span class="text-sm text-base-content/70 break-all">{@item_name}</span>
          </div>
          <button
            id="actions-close"
            type="button"
            class="btn btn-sm btn-ghost"
            phx-click={hide()}
            aria-label="Close"
          >
            <.icon name="hero-x-mark" class="h-4 w-4" />
          </button>
        </div>

        <section id="actions-run-control" class="mt-4 flex flex-col gap-2">
          <h4 class="text-xs font-semibold uppercase tracking-wide text-base-content/60">
            Run control
          </h4>
          <button
            :if={@show_restart_all}
            id="restart-all"
            type="button"
            phx-click={hide() |> JS.push("restart_all")}
            disabled={!restartable_group?(@item)}
            class="btn btn-soft btn-warning justify-start"
          >
            <.icon name="hero-arrow-path" class="h-4 w-4" /> Restart all `{@item_name}`
          </button>
          <button
            id="restart"
            type="button"
            phx-click={hide() |> JS.push("restart")}
            disabled={!restartable?(@item, @item_status, @selected_task_ids)}
            class="btn btn-soft btn-warning justify-start"
          >
            <.icon name="hero-arrow-path" class="h-4 w-4" />
            {action_label("Restart", @item, @item_name)}
          </button>
          <button
            id="cancel"
            type="button"
            phx-click={hide() |> JS.push("cancel")}
            disabled={!cancelable?(@item, @item_status, @selected_task_ids)}
            class="btn btn-soft btn-error justify-start"
          >
            <.icon name="hero-x-mark" class="h-4 w-4" />
            {action_label("Cancel", @item, @item_name)}
          </button>
        </section>

        <section
          :if={HealthCheckComponent.target(@item)}
          id="actions-diagnostics"
          class="mt-4 flex flex-col gap-2"
        >
          <h4 class="text-xs font-semibold uppercase tracking-wide text-base-content/60">
            Diagnostics
          </h4>
          <HealthCheckComponent.trigger
            id="health-check"
            on_click={hide()}
            class="btn btn-soft btn-info justify-start"
          >
            Health check
          </HealthCheckComponent.trigger>
        </section>
      </div>
      <div class="modal-backdrop" phx-click={hide()}></div>
    </dialog>
    """
  end

  defp show, do: JS.add_class("modal-open", to: @modal)
  defp hide, do: JS.remove_class("modal-open", to: @modal)

  defp cancelable?([%Task{} | _tasks] = tasks, _status, selected_ids),
    do: MappedTasks.cancelable?(tasks, selected_ids)

  defp cancelable?(%Task{}, status, _selected_ids), do: TaskStatus.cancellable?(status)
  defp cancelable?(_item, _status, _selected_ids), do: false

  defp restartable?([%Task{} | _tasks] = tasks, _status, selected_ids),
    do: MappedTasks.restartable?(tasks, selected_ids)

  defp restartable?(_item, status, _selected_ids), do: TaskStatus.restartable?(status)

  defp restartable_group?(tasks), do: MappedTasks.restartable?(tasks)

  defp action_label(action, [_task | _tasks], _item_name), do: "#{action} selected"
  defp action_label(action, _item, item_name), do: "#{action} `#{item_name}`"
end
