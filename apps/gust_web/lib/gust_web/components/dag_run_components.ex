defmodule GustWeb.DagRunComponents do
  @moduledoc false

  use Phoenix.Component
  use Gettext, backend: GustWeb.Gettext

  import GustWeb.CoreComponents, only: [icon: 1]

  def status_filter_options(schema) do
    options =
      Enum.map(Ecto.Enum.values(schema, :status), fn status ->
        {status |> to_string() |> String.replace("_", " "), to_string(status)}
      end)

    [{"All statuses", ""} | options]
  end

  attr :status, :atom, required: true
  attr :rest, :global, doc: "data-testid, etc."

  def status_badge(assigns) do
    ~H"""
    <div
      {@rest}
      class={[
        "badge",
        "badge-outline",
        case @status do
          :succeeded -> "badge-success"
          :failed -> "badge-error"
          :skipped -> "badge-warning"
          :retrying -> "badge-warning"
          :waiting -> "badge-warning"
          :upstream_failed -> "badge-warning"
          _ -> "badge-info"
        end
      ]}
    >
      {@status}
    </div>
    """
  end

  attr :level, :string, required: true

  def log_badge(assigns) do
    ~H"""
    <div class={[
      "badge",
      "badge-soft",
      case @level do
        "debug" -> "badge-info"
        "info" -> "badge-info"
        "warn" -> "badge-warning"
        "error" -> "badge-error"
      end
    ]}>
      {@level}
    </div>
    """
  end

  attr :id, :string, required: true
  attr :selected, :boolean, default: false
  attr :status, :atom, default: nil

  attr :progress, :map,
    default: nil,
    doc: "`%{done: n, total: n}` for a running mapped task; fills the cell bottom-up"

  def task_cell(assigns) do
    ~H"""
    <div
      id={"#{@id}"}
      class={[
        "task-grid-cell border rounded",
        if(@status, do: "status-#{@status} active", else: "status-none"),
        @selected && "selected",
        @status && "task-grid-cell--#{@status}",
        @progress && "task-grid-cell--progress"
      ]}
      style={@progress && "--progress: #{progress_percent(@progress)}%"}
      data-progress={@progress && "#{@progress.done}/#{@progress.total}"}
      title={@progress && "#{@progress.done}/#{@progress.total} done"}
    >
    </div>
    """
  end

  defp progress_percent(%{done: done, total: total}), do: div(done * 100, total)

  attr :run_id, :integer, required: true
  attr :name, :string, required: true
  attr :navigate, :string, required: true
  attr :rest, :global
  attr :task_data, :map, default: nil

  def interactive_task_cell(assigns) do
    if assigns[:task_data] do
      ~H"""
      <.link navigate={@navigate} {@rest}>
        <.task_cell
          selected={@task_data[:selected]}
          status={@task_data[:status]}
          progress={@task_data[:progress]}
          id={"#{@name}-at-run-#{@run_id}"}
        />
      </.link>
      """
    else
      ~H"""
      <.task_cell id={"#{@name}-at-run-#{@run_id}"} />
      """
    end
  end

  attr :id, :string, default: nil
  attr :icon, :string, required: true, doc: "a hero icon name, e.g. `hero-chart-bar`"
  attr :title, :string, required: true
  attr :class, :any, default: nil
  slot :inner_block, doc: "shown at the end of the title row, e.g. a badge"

  @doc """
  The header of a dashboard card: a darker bar with an icon and a title.
  """
  def card_header(assigns) do
    ~H"""
    <section id={@id} class={["dag-card__header", @class]}>
      <div class="dag-card__title-row">
        <h3 class="dag-card__title dag-card__title-with-icon text-base">
          <.icon name={@icon} class="h-5 w-5 text-sky-600" />
          <span>{@title}</span>
        </h3>
        {render_slot(@inner_block)}
      </div>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :value, :any, required: true

  attr :open_href, :string,
    default: nil,
    doc: "when set, adds an action opening the JSON on its own page"

  attr :rest, :global, doc: "data-testid, etc."

  def json_viewer(assigns) do
    assigns =
      assign(
        assigns,
        :json,
        Jason.encode_to_iodata!(assigns.value, pretty: true, escape_html: true)
      )

    ~H"""
    <div id={@id} class="json-viewer" phx-hook="JsonViewer" {@rest}>
      <div id={"#{@id}-toolbar"} class="json-viewer__toolbar">
        <button
          type="button"
          id={"#{@id}-expand-all"}
          class="json-viewer__action"
          data-json-action="expand-all"
          title="Expand all"
        >
          <.icon name="hero-arrows-pointing-out" class="size-3.5" /> Expand all
        </button>
        <button
          type="button"
          id={"#{@id}-collapse-all"}
          class="json-viewer__action"
          data-json-action="collapse-all"
          title="Collapse all"
        >
          <.icon name="hero-arrows-pointing-in" class="size-3.5" /> Collapse all
        </button>
        <button
          type="button"
          id={"#{@id}-copy"}
          class="json-viewer__action"
          data-json-action="copy"
          title="Copy JSON"
        >
          <.icon name="hero-clipboard-document" class="size-3.5" />
          <span data-json-copy-label>Copy</span>
        </button>
        <a
          :if={@open_href}
          id={"#{@id}-open"}
          href={@open_href}
          target="_blank"
          rel="noopener noreferrer"
          class="json-viewer__action"
          title="Open in a new tab"
        >
          <.icon name="hero-arrow-top-right-on-square" class="size-3.5" /> Open
        </a>
      </div>
      <pre id={"#{@id}-code"} class="json-viewer__source">{@json}</pre>
      <div id={"#{@id}-tree"} class="json-viewer__tree" phx-update="ignore"></div>
    </div>
    """
  end
end
