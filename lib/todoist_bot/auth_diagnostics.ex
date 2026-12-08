defmodule TodoistBot.AuthDiagnostics do
  @moduledoc "Secret-free, fixed-schema provider metadata; never changes authentication behavior."
  require Logger

  @endpoints ["oauth_exchange", "sync", "uploads"]
  @error_codes [
    477,
    "invalid_grant",
    "invalid_client",
    "invalid_scope",
    "unsupported_grant_type",
    "access_denied",
    "invalid_request",
    "invalid_token"
  ]

  def observe(endpoint, result) when endpoint in @endpoints do
    fields =
      case result do
        {:ok, %{status: status, body: body}} when is_integer(status) and status in 100..599 ->
          base = %{status: status, error_code: error_code(body)}

          if endpoint == "oauth_exchange" and status == 200 and is_map(body) and
               is_binary(body["access_token"]) do
            Map.merge(base, %{
              expires_in: expires_in(body["expires_in"]),
              refresh_token_present:
                is_binary(body["refresh_token"]) and byte_size(body["refresh_token"]) > 0
            })
          else
            base
          end

        _ ->
          %{status: nil, error_code: "transport_or_unrecognized_response"}
      end

    event =
      Map.merge(fields, %{
        event: "todoist_auth_diagnostic",
        endpoint: endpoint,
        observed_at: DateTime.utc_now() |> DateTime.to_iso8601()
      })

    Logger.info(fn -> Jason.encode!(event) end)
    result
  end

  def observe(_, result), do: result

  defp error_code(body) when is_map(body) do
    code = body["error_code"] || body["error"]
    if code in @error_codes, do: code, else: "unclassified"
  end

  defp error_code(_), do: "unclassified"

  defp expires_in(value) when is_integer(value) and value in 0..31_536_000, do: value
  defp expires_in(_), do: nil
end
