defmodule TodoistBot.Todoist.API do
  @adapter Application.compile_env!(:todoist_bot, :todoist_adapter)

  @callback request(request :: Req.Request.t()) ::
              {:ok, Req.Response.t()} | {:error, Exception.t()}

  def get_access_token(auth_code) do
    body = %{
      client_id: Application.fetch_env!(:todoist_bot, :todoist_app_client_id),
      client_secret: Application.fetch_env!(:todoist_bot, :todoist_app_client_secret),
      code: auth_code
    }

    [
      url: "https://todoist.com/oauth/access_token",
      json: body,
      method: :post,
      retry: false,
      redirect: false,
      retry_log_level: false
    ]
    |> Req.new()
    |> @adapter.request()
    |> then_observe("oauth_exchange")
  end

  def new(access_token, options \\ []) do
    [
      base_url: "https://api.todoist.com",
      auth: {:bearer, access_token},
      redirect: false,
      retry: false,
      retry_log_level: false,
      decode_body: true,
      compressed: false,
      receive_timeout: 30_000
    ]
    |> Req.new()
    |> Req.merge(options)
  end

  def request(url, access_token, options \\ []) do
    access_token
    |> new([url: url] ++ options)
    |> @adapter.request()
    |> then_observe(endpoint(url))
  end

  defp then_observe(result, endpoint), do: TodoistBot.AuthDiagnostics.observe(endpoint, result)

  defp endpoint("api/v1/sync"), do: "sync"
  defp endpoint("api/v1/uploads"), do: "uploads"
  defp endpoint(_), do: nil
end
