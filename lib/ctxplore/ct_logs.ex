defmodule Ctxplore.CtLogs do
  @moduledoc """
  Certificate Transparency Log monitoring service.

  This module handles fetching and caching data from Certificate Transparency logs worldwide.
  It provides real-time monitoring with parallel processing and intelligent caching.
  """

  use GenServer
  require Logger

  @ct_log_list_url "https://www.gstatic.com/ct/log_list/v3/log_list.json"
  @request_timeout 2_000
  @max_concurrent_requests 100
  @refresh_interval :timer.seconds(10)
  @cache_file "ct_log_cache.ets"

  defstruct [
    :logs,
    :stats,
    :last_updated,
    :loading,
    :progress
  ]

  @type log_status :: :operational | :error_timeout | :error_connection | :error_http | :error_unknown | :rate_limited

  @type ct_log :: %{
    description: String.t(),
    operator: String.t(),
    url: String.t(),
    state: String.t(),
    tree_size: non_neg_integer() | :unknown,
    timestamp: String.t() | :unknown,
    status: log_status(),
    response_time: float() | nil,
    using_cached_data: boolean(),
    last_successful_query: String.t() | nil
  }

  @type stats :: %{
    total_logs: non_neg_integer(),
    operational_logs: non_neg_integer(),
    cached_logs: non_neg_integer(),
    error_logs: non_neg_integer(),
    total_operators: non_neg_integer(),
    total_certificates: non_neg_integer(),
    operational_percentage: float(),
    cached_percentage: float(),
    query_time: float()
  }

  @type progress :: %{
    completed: non_neg_integer(),
    total: non_neg_integer(),
    percentage: float()
  }

  @type state :: %__MODULE__{
    logs: [ct_log()] | nil,
    stats: stats() | nil,
    last_updated: DateTime.t() | nil,
    loading: boolean(),
    progress: progress() | nil
  }

  ## Client API

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc "Get current CT logs data"
  def get_data do
    GenServer.call(__MODULE__, :get_data)
  end

  @doc "Trigger manual refresh of CT logs data"
  def refresh do
    GenServer.cast(__MODULE__, :refresh)
  end

  @doc "Subscribe to data updates"
  def subscribe do
    Phoenix.PubSub.subscribe(Ctxplore.PubSub, "ct_logs")
  end

  ## Server Implementation

  @impl true
  def init(_opts) do
    # Load cache from persistent storage
    load_cache()

    # Initial state
    state = %__MODULE__{
      logs: nil,
      stats: nil,
      last_updated: nil,
      loading: false,
      progress: nil
    }

    # Schedule initial data fetch
    send(self(), :initial_fetch)

    # Schedule periodic refresh
    Process.send_after(self(), :periodic_refresh, @refresh_interval)

    {:ok, state}
  end

  @impl true
  def handle_call(:get_data, _from, state) do
    data = %{
      logs: state.logs || [],
      stats: state.stats || %{},
      last_updated: state.last_updated,
      loading: state.loading,
      progress: state.progress
    }
    {:reply, data, state}
  end

  @impl true
  def handle_cast(:refresh, %{loading: true} = state) do
    # Already refreshing, ignore
    {:noreply, state}
  end

  def handle_cast(:refresh, state) do
    # Start refresh
    send(self(), :fetch_data)
    {:noreply, %{state | loading: true, progress: %{completed: 0, total: 0, percentage: 0}}}
  end

  @impl true
  def handle_info(:initial_fetch, state) do
    send(self(), :fetch_data)
    {:noreply, %{state | loading: true}}
  end

  def handle_info(:periodic_refresh, state) do
    # Schedule next refresh
    Process.send_after(self(), :periodic_refresh, @refresh_interval)

    # Trigger refresh if not already loading
    if not state.loading do
      send(self(), :fetch_data)
      {:noreply, %{state | loading: true, progress: %{completed: 0, total: 0, percentage: 0}}}
    else
      {:noreply, state}
    end
  end

  def handle_info(:fetch_data, state) do
    # Spawn task to fetch data without blocking GenServer
    Task.start_link(fn -> fetch_and_update_data() end)
    {:noreply, state}
  end

  def handle_info({:data_updated, data}, _state) do
    new_state = %__MODULE__{
      logs: data.logs,
      stats: data.stats,
      last_updated: DateTime.utc_now(),
      loading: false,
      progress: %{completed: data.total, total: data.total, percentage: 100.0}
    }

    # Broadcast update to subscribers
    Phoenix.PubSub.broadcast(Ctxplore.PubSub, "ct_logs", {:ct_logs_updated, new_state})

    {:noreply, new_state}
  end

  def handle_info({:progress_updated, progress}, state) do
    new_state = %{state | progress: progress}

    # Broadcast progress update
    Phoenix.PubSub.broadcast(Ctxplore.PubSub, "ct_logs", {:ct_logs_progress, progress})

    {:noreply, new_state}
  end

  ## Private Functions

  defp fetch_and_update_data do
    Logger.info("Starting CT logs data fetch...")
    start_time = System.monotonic_time(:millisecond)

    with {:ok, logs} <- fetch_ct_logs(),
         {logs_with_stats, stats} <- fetch_logs_stats_parallel(logs) do

      query_time = (System.monotonic_time(:millisecond) - start_time) / 1000
      stats = Map.put(stats, :query_time, query_time)

      # Save cache
      save_cache()

      # Send update to GenServer
      send(__MODULE__, {:data_updated, %{logs: logs_with_stats, stats: stats, total: length(logs)}})

      Logger.info("CT logs data fetch completed in #{query_time}s")
    else
      {:error, reason} ->
        Logger.error("Failed to fetch CT logs data: #{inspect(reason)}")
    end
  end

  defp fetch_ct_logs do
    Logger.info("Fetching CT log list from #{@ct_log_list_url}")

    case Req.get(@ct_log_list_url, receive_timeout: @request_timeout, retry: false) do
      {:ok, %{status: 200, body: body}} ->
        all_logs =
          body["operators"]
          |> Enum.flat_map(fn operator ->
            operator_name = operator["name"] || "Unknown"

            (operator["logs"] || [])
            |> Enum.map(fn log ->
              log
              |> Map.put("operator", operator_name)
              |> convert_keys_to_atoms()
            end)
          end)
          |> Enum.filter(fn log ->
            # Filter out bogus CT logs
            log.url != "https://ct.example.com/bogus/"
          end)

        # Cache the successful logs list
        cache_logs_list(all_logs)

        Logger.info("Fetched #{length(all_logs)} CT logs (after filtering)")
        {:ok, all_logs}

      {:ok, %{status: status}} ->
        Logger.warning("Failed to fetch CT logs list (HTTP #{status}), trying cached version")
        get_cached_logs_list()

      {:error, reason} ->
        Logger.warning("Failed to fetch CT logs list (#{inspect(reason)}), trying cached version")
        get_cached_logs_list()
    end
  end

  defp fetch_logs_stats_parallel(logs) do
    total = length(logs)
    Logger.info("Starting parallel queries for #{total} CT logs...")

    # Initialize stats
    stats = %{
      total_logs: total,
      operational_logs: 0,
      cached_logs: 0,
      error_logs: 0,
      total_operators: 0,
      total_certificates: 0,
      operational_percentage: 0.0,
      cached_percentage: 0.0
    }

    # Process logs in parallel with limited concurrency
    logs_with_stats =
      logs
      |> Task.async_stream(
        &fetch_log_stats/1,
        max_concurrency: @max_concurrent_requests,
        timeout: @request_timeout + 5_000,
        on_timeout: :kill_task
      )
      |> Enum.with_index()
      |> Enum.map(fn {{:ok, result}, index} ->
        # Update progress
        completed = index + 1
        percentage = Float.round(completed / total * 100, 1)

        if rem(completed, 10) == 0 or completed == total do
          progress = %{completed: completed, total: total, percentage: percentage}
          send(__MODULE__, {:progress_updated, progress})
        end

        result
      end)

    # Calculate final stats
    final_stats = calculate_stats(logs_with_stats, stats)

    {logs_with_stats, final_stats}
  end

  defp fetch_log_stats(log) do
    log_url = log.url

    base_stats = %{
      description: log[:description] || "No description available",
      operator: log[:operator] || "Unknown",
      url: log_url,
      state: get_in(log, [:state, :current_state]) || "unknown",
      tree_size: :unknown,
      timestamp: :unknown,
      status: :unknown,
      response_time: nil,
      using_cached_data: false,
      last_successful_query: nil
    }

    case fetch_log_sth(log_url) do
      {:ok, sth_data, response_time} ->
        current_stats = %{
          tree_size: sth_data["tree_size"] || :unknown,
          timestamp: sth_data["timestamp"] || :unknown,
          status: :operational,
          response_time: response_time,
          using_cached_data: false,
          last_successful_query: DateTime.utc_now() |> DateTime.to_iso8601()
        }

        stats = Map.merge(base_stats, current_stats)

        # Cache successful data
        cache_log_data(log_url, current_stats)

        stats

      {:error, reason} ->
        # Handle rate limiting specially
        if reason == :rate_limited do
          # For rate limited requests, try to use cached data but don't mark as error
          case get_cached_log_data(log_url) do
            {:ok, cached_data} ->
              Map.merge(base_stats, %{
                tree_size: cached_data.tree_size,
                timestamp: cached_data.timestamp,
                status: :operational,  # Keep as operational if we have cached data
                using_cached_data: true,
                last_successful_query: cached_data.last_successful_query,
                response_time: nil
              })

            :error ->
              # No cached data available, skip this log for now
              Map.merge(base_stats, %{status: :rate_limited})
          end
        else
          # Try to use cached data for other errors
          case get_cached_log_data(log_url) do
            {:ok, cached_data} ->
              Map.merge(base_stats, %{
                tree_size: cached_data.tree_size,
                timestamp: cached_data.timestamp,
                status: :error_connection,
                using_cached_data: true,
                last_successful_query: cached_data.last_successful_query
              })

            :error ->
              Map.merge(base_stats, %{status: :error_connection})
          end
        end
    end
  end

  defp fetch_log_sth(log_url) do
    sth_url = "#{log_url}ct/v1/get-sth"
    start_time = System.monotonic_time(:millisecond)

    case Req.get(sth_url, receive_timeout: @request_timeout, retry: false) do
      {:ok, %{status: 200, body: body}} ->
        response_time = System.monotonic_time(:millisecond) - start_time
        {:ok, body, response_time}

      {:ok, %{status: 429}} ->
        # Rate limited - wait a bit and return rate limit error
        Process.sleep(100)  # Brief delay to be respectful
        {:error, :rate_limited}

      {:ok, %{status: status}} ->
        {:error, "HTTP #{status}"}

      {:error, %{reason: :timeout}} ->
        {:error, :timeout}

      {:error, %{reason: reason}} ->
        {:error, reason}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp calculate_stats(logs_with_stats, base_stats) do
    operators = MapSet.new()

    {operational, cached, total_certs, operators} =
      Enum.reduce(logs_with_stats, {0, 0, 0, operators}, fn log, {op, cache, certs, ops} ->
        ops = MapSet.put(ops, log.operator)

        case {log.status, log.using_cached_data} do
          {:operational, false} ->
            certs = if is_integer(log.tree_size), do: certs + log.tree_size, else: certs
            {op + 1, cache, certs, ops}

          {:rate_limited, _} ->
            # Rate limited logs with cached data count as cached
            certs = if is_integer(log.tree_size), do: certs + log.tree_size, else: certs
            {op, cache + 1, certs, ops}

          {_, true} ->
            certs = if is_integer(log.tree_size), do: certs + log.tree_size, else: certs
            {op, cache + 1, certs, ops}

          _ ->
            {op, cache, certs, ops}
        end
      end)

    total = base_stats.total_logs
    error_logs = total - operational - cached

    %{
      base_stats |
      operational_logs: operational,
      cached_logs: cached,
      error_logs: error_logs,
      total_operators: MapSet.size(operators),
      total_certificates: total_certs,
      operational_percentage: if(total > 0, do: Float.round(operational / total * 100, 1), else: 0.0),
      cached_percentage: if(total > 0, do: Float.round(cached / total * 100, 1), else: 0.0)
    }
  end

  # Cache management
  defp load_cache do
    case :ets.file2tab(String.to_charlist(@cache_file)) do
      {:ok, _table} ->
        Logger.info("Loaded CT logs cache")

      {:error, _reason} ->
        # Create new cache table
        :ets.new(:ct_logs_cache, [:named_table, :public, :set])
        Logger.info("Created new CT logs cache")
    end
  end

  defp save_cache do
    case :ets.tab2file(:ct_logs_cache, String.to_charlist(@cache_file)) do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.warning("Failed to save cache: #{inspect(reason)}")
    end
  end

  defp cache_log_data(log_url, data) do
    cache_data = %{
      tree_size: data.tree_size,
      timestamp: data.timestamp,
      last_successful_query: data.last_successful_query,
      response_time: data.response_time
    }

    :ets.insert(:ct_logs_cache, {log_url, cache_data})
  end

  defp get_cached_log_data(log_url) do
    case :ets.lookup(:ct_logs_cache, log_url) do
      [{^log_url, data}] ->
        {:ok, data}
      [] ->
        :error
    end
  end

  defp cache_logs_list(logs) do
    cache_data = %{
      logs: logs,
      cached_at: DateTime.utc_now() |> DateTime.to_iso8601()
    }
    :ets.insert(:ct_logs_cache, {"ct_logs_list", cache_data})
  end

  defp get_cached_logs_list do
    case :ets.lookup(:ct_logs_cache, "ct_logs_list") do
      [{"ct_logs_list", data}] ->
        Logger.info("Using cached CT logs list (#{length(data.logs)} logs, cached at #{data.cached_at})")
        {:ok, data.logs}
      [] ->
        {:error, "No cached logs list available"}
    end
  end

  defp convert_keys_to_atoms(map) when is_map(map) do
    map
    |> Enum.map(fn {k, v} -> {String.to_atom(k), convert_keys_to_atoms(v)} end)
    |> Enum.into(%{})
  end

  defp convert_keys_to_atoms(list) when is_list(list) do
    Enum.map(list, &convert_keys_to_atoms/1)
  end

  defp convert_keys_to_atoms(value), do: value
end
