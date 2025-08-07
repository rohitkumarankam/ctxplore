defmodule CtxploreWeb.ApiController do
  use CtxploreWeb, :controller

  alias Ctxplore.CtLogs

  def logs(conn, _params) do
    data = CtLogs.get_data()

    response = %{
      logs: data.logs || [],
      stats: data.stats || %{},
      last_updated: data.last_updated,
      loading: data.loading || false,
      progress: data.progress
    }

    json(conn, response)
  end

  def refresh(conn, _params) do
    case CtLogs.get_data() do
      %{loading: true} ->
        json(conn, %{status: "already_refreshing"})

      _ ->
        CtLogs.refresh()
        json(conn, %{status: "refresh_started"})
    end
  end

  def health(conn, _params) do
    data = CtLogs.get_data()

    status = cond do
      data.loading -> "refreshing"
      is_nil(data.last_updated) -> "initializing"
      length(data.logs || []) > 0 -> "healthy"
      true -> "error"
    end

    response = %{
      status: status,
      last_updated: data.last_updated,
      total_logs: get_in(data.stats, [:total_logs]) || 0,
      operational_logs: get_in(data.stats, [:operational_logs]) || 0,
      uptime_seconds: :erlang.statistics(:wall_clock) |> elem(0) |> div(1000)
    }

    json(conn, response)
  end
end
