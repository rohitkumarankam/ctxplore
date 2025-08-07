defmodule CtxploreWeb.DashboardLive do
  use CtxploreWeb, :live_view

  alias Ctxplore.CtLogs

  @impl true
  def mount(_params, _session, socket) do
    # Subscribe to CT logs updates
    if connected?(socket) do
      CtLogs.subscribe()
    end

    # Get initial data
    data = CtLogs.get_data()

    initial_count = data.stats[:total_certificates] || 0

    socket =
      socket
      |> assign(:logs, data.logs || [])
      |> assign(:stats, data.stats || %{})
      |> assign(:last_updated, data.last_updated)
      |> assign(:loading, data.loading || false)
      |> assign(:progress, data.progress)
      |> assign(:previous_count, 0)
      |> assign(:animated_count, 0)  # Start from 0 for initial animation
      |> assign(:target_count, initial_count)
      |> assign(:is_animating, false)
      |> assign(:change_since_last, 0)
      |> assign(:certificates_per_second, 0)
      |> assign(:show_rate, false)
      |> assign(:last_update_time, nil)

    # Start initial animation if we have a count to animate to
    socket =
      if initial_count > 0 do
        start_counter_animation(socket, 0, initial_count)
      else
        socket
      end

    {:ok, socket}
  end

  @impl true
  def handle_info({:ct_logs_updated, state}, socket) do
    # Store the previous certificate count and time before updating
    previous_count = get_in(socket.assigns, [:stats, :total_certificates]) || 0
    new_count = state.stats[:total_certificates] || 0
    change_amount = new_count - previous_count
    current_time = DateTime.utc_now()
    last_update_time = socket.assigns[:last_update_time]

    # Calculate certificates per second
    {certificates_per_second, show_rate} =
      if previous_count > 0 and change_amount > 0 and last_update_time do
        time_diff_seconds = DateTime.diff(current_time, last_update_time, :second)
        if time_diff_seconds > 0 do
          rate = change_amount / time_diff_seconds
          {round(rate), true}
        else
          {0, false}
        end
      else
        {0, false}
      end

    socket =
      socket
      |> assign(:logs, state.logs)
      |> assign(:stats, state.stats)
      |> assign(:last_updated, state.last_updated)
      |> assign(:loading, state.loading)
      |> assign(:progress, state.progress)
      |> assign(:previous_count, previous_count)
      |> assign(:target_count, new_count)
      |> assign(:change_since_last, change_amount)
      |> assign(:certificates_per_second, certificates_per_second)
      |> assign(:show_rate, show_rate)
      |> assign(:last_update_time, current_time)

    # Start animation if the count has increased and we have a previous count
    socket =
      if new_count > previous_count and previous_count > 0 do
        start_counter_animation(socket, previous_count, new_count)
      else
        socket
        |> assign(:animated_count, new_count)
      end

    {:noreply, socket}
  end

  def handle_info({:ct_logs_progress, progress}, socket) do
    socket = assign(socket, :progress, progress)
    {:noreply, socket}
  end

  def handle_info(:animate_counter, socket) do
    # Handle counter animation steps
    %{
      target_count: target_count,
      animation_start: start_count,
      animation_start_time: start_time
    } = socket.assigns

    # Guard against nil values
    if is_nil(target_count) or is_nil(start_count) or is_nil(start_time) do
      socket =
        socket
        |> assign(:is_animating, false)
        |> assign(:animation_start, nil)
        |> assign(:animation_start_time, nil)

      {:noreply, socket}
    else
      elapsed = System.monotonic_time(:millisecond) - start_time
      duration = 12_000 # 12 seconds

      if elapsed >= duration do
        # Animation complete
        socket =
          socket
          |> assign(:animated_count, target_count)
          |> assign(:is_animating, false)
          |> assign(:animation_start, nil)
          |> assign(:animation_start_time, nil)

        {:noreply, socket}
      else
        # Continue animation
        progress = elapsed / duration
        # Use easing function for smooth animation (ease out cubic)
        ease_progress = 1 - :math.pow(1 - progress, 3)

        # Animate main counter only
        diff = (target_count || 0) - (start_count || 0)
        new_count = (start_count || 0) + trunc(diff * ease_progress)

        socket = assign(socket, :animated_count, new_count)

        # Schedule next animation frame (approximately 60fps)
        Process.send_after(self(), :animate_counter, 16)

        {:noreply, socket}
      end
    end
  end

  # Handle any other messages gracefully
  def handle_info(_msg, socket) do
    {:noreply, socket}
  end

  # Helper function to start counter animation
  defp start_counter_animation(socket, start_count, _target_count) do
    start_time = System.monotonic_time(:millisecond)

    socket =
      socket
      |> assign(:is_animating, true)
      |> assign(:animated_count, start_count)
      |> assign(:animation_start, start_count)
      |> assign(:animation_start_time, start_time)

    # Start the animation loop
    Process.send_after(self(), :animate_counter, 16)

    socket
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-gradient-to-br from-blue-600 via-purple-600 to-blue-800">
      <!-- Navbar -->
      <nav class="bg-white/95 backdrop-blur-md shadow-xl border-b border-white/20">
        <div class="container mx-auto max-w-7xl px-4">
          <div class="flex justify-between items-center h-16">
            <div class="flex items-center space-x-3">
              <div class="p-2 bg-gradient-to-r from-blue-500 to-purple-600 rounded-lg">
                <.icon name="hero-shield-check" class="w-6 h-6 text-white" />
              </div>
              <h1 class="text-xl font-bold text-gray-800">CTXplore</h1>
            </div>
            <div class="flex items-center">
              <a
                href="https://transparency.dev/"
                target="_blank"
                rel="noopener noreferrer"
                class="inline-flex items-center px-4 py-2 text-sm font-medium text-gray-600 hover:text-gray-900 hover:bg-gray-100 rounded-lg transition-colors duration-200"
              >
                <.icon name="hero-information-circle" class="w-4 h-4 mr-2" />
                About CT
              </a>
            </div>
          </div>
        </div>
      </nav>

      <div class="container mx-auto max-w-7xl px-4 sm:px-6 lg:px-8 py-6 sm:py-8">
        <!-- Header -->
        <div class="text-center mb-8">
          <h1 class="text-4xl font-bold text-white mb-4">
            <.icon name="hero-shield-check" class="w-10 h-10 inline mr-3" />
            Certificate Transparency Explorer
          </h1>
          <p class="text-blue-100 text-lg">
            Real-time monitoring of Certificate Transparency logs worldwide
          </p>
        </div>

        <!-- Certificate Count - Featured -->
        <div class="mb-8">
          <.certificate_counter
            count={@stats[:total_certificates] || 0}
            animated_count={@animated_count || 0}
            previous_count={@previous_count || 0}
            is_animating={@is_animating || false}
            certificates_per_second={@certificates_per_second || 0}
            show_rate={@show_rate || false}
          />
        </div>

        <!-- Statistics Cards -->
        <div class="grid grid-cols-1 md:grid-cols-3 gap-4 mb-8">
          <.stat_card
            icon="hero-list-bullet"
            title="Total CT Logs"
            value={@stats[:total_logs] || "-"}
            color="blue"
          />
          <.stat_card
            icon="hero-check-circle"
            title="Operational"
            value={@stats[:operational_logs] || "-"}
            color="green"
          />
          <%!-- <.stat_card
            icon="hero-circle-stack"
            title="Using Cache"
            value={@stats[:cached_logs] || "-"}
            color="yellow"
          />
          <.stat_card
            icon="hero-x-circle"
            title="Errors"
            value={@stats[:error_logs] || "-"}
            color="red"
          /> --%>
          <.stat_card
            icon="hero-building-office"
            title="Operators"
            value={@stats[:total_operators] || "-"}
            color="indigo"
          />
        </div>

        <!-- Status Info -->
        <div class="bg-white/95 backdrop-blur-md rounded-xl shadow-xl border border-white/20 p-4 mb-6">
          <div class="flex flex-col md:flex-row md:justify-between md:items-center space-y-2 md:space-y-0">
            <div class="flex items-center space-x-4">
              <div class="flex items-center text-sm text-gray-600">
                <.icon name="hero-clock" class="w-4 h-4 mr-1" />
                Last updated: <%= format_datetime(@last_updated) %>
              </div>
              <%= if @stats[:query_time] do %>
                <div class="flex items-center text-sm text-gray-600">
                  <.icon name="hero-bolt" class="w-4 h-4 mr-1" />
                  Query time: <%= Float.round(@stats.query_time, 2) %>s
                </div>
              <% end %>
            </div>
            <div class="flex items-center space-x-2">
              <span class="inline-flex items-center px-3 py-1 rounded-full text-sm font-medium bg-green-100 text-green-800">
                <%= ((@stats[:operational_percentage] || 0) * 1.0) |> Float.round(1) %>% operational
              </span>
            </div>
          </div>

          <!-- Progress Bar -->
          <%= if @loading and @progress do %>
            <div class="mt-4">
              <div class="flex justify-between items-center mb-2">
                <span class="text-sm text-gray-600">
                  <.icon name="hero-arrow-path" class="w-4 h-4 inline animate-spin mr-1" />
                  Querying CT logs...
                </span>
                <span class="text-sm text-gray-600">
                  <%= @progress.completed %>/<%= @progress.total %>
                </span>
              </div>
              <div class="w-full bg-gray-200 rounded-full h-2">
                <div
                  class="bg-gradient-to-r from-blue-500 to-purple-600 h-2 rounded-full transition-all duration-300"
                  style={"width: #{@progress.percentage}%"}
                >
                </div>
              </div>
            </div>
          <% end %>
        </div>

        <!-- Logs Table -->
        <div class="bg-white/95 backdrop-blur-md rounded-xl shadow-xl border border-white/20 overflow-hidden">
          <div class="overflow-x-auto">
            <table class="w-full">
              <thead class="bg-gray-50/50">
                <tr>
                  <th class="px-3 sm:px-6 py-3 sm:py-4 text-left text-xs font-semibold text-gray-600 uppercase tracking-wider">
                    <.icon name="hero-list-bullet" class="w-4 h-4 inline mr-2" />
                    Log Description
                  </th>
                  <th class="px-3 sm:px-6 py-3 sm:py-4 text-left text-xs font-semibold text-gray-600 uppercase tracking-wider">
                    <.icon name="hero-building-office" class="w-4 h-4 inline mr-2" />
                    Operator
                  </th>
                  <th class="px-3 sm:px-6 py-3 sm:py-4 text-left text-xs font-semibold text-gray-600 uppercase tracking-wider">
                    <.icon name="hero-signal" class="w-4 h-4 inline mr-2" />
                    Status
                  </th>
                  <th class="px-3 sm:px-6 py-3 sm:py-4 text-left text-xs font-semibold text-gray-600 uppercase tracking-wider">
                    <.icon name="hero-chart-bar" class="w-4 h-4 inline mr-2" />
                    Tree Size
                  </th>
                  <th class="px-3 sm:px-6 py-3 sm:py-4 text-left text-xs font-semibold text-gray-600 uppercase tracking-wider">
                    <.icon name="hero-clock" class="w-4 h-4 inline mr-2" />
                    Response Time
                  </th>
                </tr>
              </thead>
              <tbody class="divide-y divide-gray-200/50">
                <%= if @loading and length(@logs) == 0 do %>
                  <tr>
                    <td colspan="5" class="px-3 sm:px-6 py-8 sm:py-12 text-center">
                      <div class="flex flex-col items-center">
                        <div class="animate-spin rounded-full h-8 w-8 border-b-2 border-blue-600 mb-4"></div>
                        <p class="text-gray-600">Loading Certificate Transparency logs...</p>
                        <%= if @progress do %>
                          <p class="text-sm text-gray-500 mt-2">
                            Progress: <%= @progress.completed %>/<%= @progress.total %> (<%= @progress.percentage %>%)
                          </p>
                        <% end %>
                      </div>
                    </td>
                  </tr>
                <% else %>
                  <%= for log <- @logs do %>
                    <tr class="hover:bg-gray-50/50 transition-colors duration-200">
                      <td class="px-3 sm:px-6 py-3 sm:py-4">
                        <div class="font-semibold text-gray-900"><%= log.description %></div>
                        <div class="text-sm text-gray-500 break-all"><%= log.url %></div>
                        <%= if log.using_cached_data do %>
                          <span class="inline-flex items-center mt-1 px-2 py-1 rounded-full text-xs font-medium bg-yellow-100 text-yellow-800">
                            <.icon name="hero-circle-stack" class="w-3 h-3 mr-1" />
                            Cached Data
                          </span>
                        <% end %>
                      </td>
                      <td class="px-3 sm:px-6 py-3 sm:py-4">
                        <span class="inline-flex items-center px-3 py-1 rounded-full text-sm font-medium bg-gradient-to-r from-blue-500 to-purple-600 text-white">
                          <%= log.operator %>
                        </span>
                      </td>
                      <td class="px-3 sm:px-6 py-3 sm:py-4">
                        <.status_badge status={log.status} using_cached={log.using_cached_data} />
                        <%= if log.using_cached_data and log.last_successful_query do %>
                          <div class="text-xs text-gray-500 mt-1">
                            Last success: <%= format_datetime_simple(log.last_successful_query) %>
                          </div>
                        <% end %>
                      </td>
                      <td class="px-3 sm:px-6 py-3 sm:py-4">
                        <span class="font-semibold text-gray-900">
                          <%= format_number(log.tree_size) %>
                        </span>
                        <%= if log.using_cached_data do %>
                          <div class="text-xs text-gray-500">From cache</div>
                        <% end %>
                      </td>
                      <td class="px-3 sm:px-6 py-3 sm:py-4">
                        <%= if log.response_time do %>
                          <span class="text-sm text-gray-600"><%= log.response_time %>ms</span>
                        <% else %>
                          <span class="text-gray-400">-</span>
                        <% end %>
                      </td>
                    </tr>
                  <% end %>
                <% end %>
              </tbody>
            </table>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # Helper components
  attr :count, :integer, required: true
  attr :animated_count, :integer, required: true
  attr :previous_count, :integer, default: 0
  attr :is_animating, :boolean, default: false
  attr :certificates_per_second, :integer, default: 0
  attr :show_rate, :boolean, default: false

  defp certificate_counter(assigns) do
    ~H"""
    <div class="certificate-counter rounded-2xl shadow-2xl border border-white/30 p-4 sm:p-6 md:p-8 text-center overflow-hidden">
      <div class="flex flex-col items-center max-w-full">
        <div class="p-3 sm:p-4 bg-white/20 backdrop-blur-sm rounded-2xl mb-4 sm:mb-6 inline-block">
          <.icon name="hero-document-text" class="w-8 h-8 sm:w-10 md:w-12 sm:h-10 md:h-12 text-white" />
        </div>
        <h2 class="text-white text-lg font-semibold mb-2 uppercase tracking-wider">
          Total Certificate Log Entries
        </h2>
        <div class="text-4xl sm:text-5xl md:text-6xl lg:text-7xl font-bold text-white mb-2 font-mono tracking-tighter leading-none overflow-hidden">
          <span
            id="certificate-count"
            class={if @is_animating, do: "counter-update", else: ""}
            style="word-break: break-all;"
          >
            <%= format_certificate_number(@animated_count) %>
          </span>
        </div>
        <p class="text-white/80 text-xs sm:text-sm px-2">
          Across all Certificate Transparency logs.
        </p>
        <%= if @show_rate and @certificates_per_second > 0 do %>
          <div class="mt-3 sm:mt-4 inline-flex items-center px-2 sm:px-3 py-1 rounded-full text-xs sm:text-sm font-medium bg-blue-400/20 text-white border border-blue-400/30">
            <.icon name="hero-clock" class="w-3 h-3 sm:w-4 sm:h-4 mr-1" />
            <span class="whitespace-nowrap"><%= @certificates_per_second %> certs/sec</span>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  attr :icon, :string, required: true
  attr :title, :string, required: true
  attr :value, :any, required: true
  attr :color, :string, default: "blue"

  defp stat_card(assigns) do
    {bg_class, text_class} = case assigns.color do
      "blue" -> {"bg-blue-100", "text-blue-600"}
      "green" -> {"bg-green-100", "text-green-600"}
      "yellow" -> {"bg-yellow-100", "text-yellow-600"}
      "red" -> {"bg-red-100", "text-red-600"}
      "indigo" -> {"bg-indigo-100", "text-indigo-600"}
      "amber" -> {"bg-amber-100", "text-amber-600"}
      _ -> {"bg-gray-100", "text-gray-600"}
    end

    assigns = assign(assigns, bg_class: bg_class, text_class: text_class)

    ~H"""
    <div class="bg-white/95 backdrop-blur-md rounded-xl shadow-xl border border-white/20 p-4 text-center transform transition-all duration-300 hover:-translate-y-1 hover:shadow-2xl">
      <div class={"p-3 rounded-lg mb-3 #{@bg_class} inline-block"}>
        <.icon name={@icon} class={"w-6 h-6 #{@text_class}"} />
      </div>
      <h3 class={"text-2xl font-bold #{@text_class} mb-1"}><%= @value %></h3>
      <p class="text-sm text-gray-600"><%= @title %></p>
    </div>
    """
  end

  attr :status, :atom, required: true
  attr :using_cached, :boolean, default: false

  defp status_badge(assigns) do
    ~H"""
    <%= case @status do %>
      <% :operational -> %>
        <span class="inline-flex items-center px-2 py-1 rounded-full text-xs font-medium bg-green-100 text-green-800">
          <.icon name="hero-check-circle" class="w-3 h-3 mr-1" />
          Operational
        </span>
      <% :error_timeout -> %>
        <span class="inline-flex items-center px-2 py-1 rounded-full text-xs font-medium bg-red-100 text-red-800">
          <.icon name="hero-clock" class="w-3 h-3 mr-1" />
          <%= if @using_cached, do: "Timeout (Cached)", else: "Timeout" %>
        </span>
      <% :error_connection -> %>
        <span class="inline-flex items-center px-2 py-1 rounded-full text-xs font-medium bg-red-100 text-red-800">
          <.icon name="hero-wifi" class="w-3 h-3 mr-1" />
          <%= if @using_cached, do: "Connection Error (Cached)", else: "Connection Error" %>
        </span>
      <% :error_http -> %>
        <span class="inline-flex items-center px-2 py-1 rounded-full text-xs font-medium bg-red-100 text-red-800">
          <.icon name="hero-exclamation-triangle" class="w-3 h-3 mr-1" />
          <%= if @using_cached, do: "HTTP Error (Cached)", else: "HTTP Error" %>
        </span>
      <% :rate_limited -> %>
        <span class="inline-flex items-center px-2 py-1 rounded-full text-xs font-medium bg-yellow-100 text-yellow-800">
          <.icon name="hero-clock" class="w-3 h-3 mr-1" />
          Rate Limited
        </span>
      <% _ -> %>
        <span class="inline-flex items-center px-2 py-1 rounded-full text-xs font-medium bg-gray-100 text-gray-800">
          <.icon name="hero-question-mark-circle" class="w-3 h-3 mr-1" />
          <%= if @using_cached, do: "Unknown (Cached)", else: "Unknown" %>
        </span>
    <% end %>
    """
  end

  # Helper functions
  defp format_certificate_number(nil), do: "0"
  defp format_certificate_number(:unknown), do: "Unknown"
  defp format_certificate_number(num) when is_integer(num) do
    # Format with thousands separators
    num
    |> Integer.to_string()
    |> String.graphemes()
    |> Enum.reverse()
    |> Enum.chunk_every(3)
    |> Enum.map(&Enum.join/1)
    |> Enum.join(",")
    |> String.reverse()
  end
  defp format_certificate_number(num), do: "#{num}"

  defp format_number(nil), do: "-"
  defp format_number(:unknown), do: "Unknown"
  defp format_number(num) when is_integer(num) do
    cond do
      num >= 1_000_000 -> "#{Float.round(num / 1_000_000, 1)}M"
      num >= 1_000 -> "#{Float.round(num / 1_000, 1)}K"
      true -> "#{num}"
    end
  end
  defp format_number(num), do: "#{num}"

  defp format_datetime(nil), do: "Never"
  defp format_datetime(%DateTime{} = dt) do
    Calendar.strftime(dt, "%Y-%m-%d %H:%M:%S UTC")
  end

  defp format_datetime_simple(dt_string) when is_binary(dt_string) do
    case DateTime.from_iso8601(dt_string) do
      {:ok, dt, _} -> Calendar.strftime(dt, "%m/%d %H:%M")
      _ -> "Invalid"
    end
  end
  defp format_datetime_simple(_), do: "Invalid"
end
