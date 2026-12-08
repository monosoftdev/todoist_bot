defmodule TodoistBot.AuthDiagnosticsTest do
  use ExUnit.Case, async: false
  import ExUnit.CaptureLog
  import Mox
  alias TodoistBot.Todoist.API
  alias TodoistBot.AuthDiagnostics
  setup :verify_on_exit!

  setup do
    previous = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous) end)
    :ok
  end

  defp event(log) do
    log
    |> String.split("\n")
    |> Enum.find(&String.contains?(&1, "todoist_auth_diagnostic"))
    |> then(&Regex.run(~r/(\{.*\})/, &1, capture: :all_but_first))
    |> hd()
    |> Jason.decode!()
  end

  test "real exchange boundary reports only mode metadata and preserves the response" do
    Application.put_env(:todoist_bot, :todoist_app_client_secret, "test-client")

    for body <- [
          %{"access_token" => "PRIVATE-ACCESS"},
          %{
            "access_token" => "PRIVATE-ACCESS",
            "refresh_token" => "PRIVATE-REFRESH",
            "expires_in" => 3600
          }
        ] do
      result = {:ok, %Req.Response{status: 200, body: Map.put(body, "extra", "PRIVATE-BODY")}}
      expect(API.Mock, :request, fn _ -> result end)

      log =
        capture_log([level: :info], fn ->
          assert API.get_access_token("PRIVATE-CODE") == result
        end)

      data = event(log)
      assert data["endpoint"] == "oauth_exchange"
      assert data["expires_in"] == body["expires_in"]
      assert data["refresh_token_present"] == Map.has_key?(body, "refresh_token")
      assert {:ok, _, 0} = DateTime.from_iso8601(data["observed_at"])
      refute log =~ "PRIVATE"

      assert Enum.sort(Map.keys(data)) ==
               ~w(endpoint error_code event expires_in observed_at refresh_token_present status)
    end
  end

  test "real sync and upload boundaries preserve responses without content or headers" do
    for {path, endpoint, status} <- [
          {"api/v1/sync", "sync", 401},
          {"api/v1/uploads", "uploads", 403},
          {"api/v1/sync", "sync", 200}
        ] do
      result =
        {:ok,
         %Req.Response{
           status: status,
           body: %{"error_code" => 477, "error" => "PRIVATE-TASK"},
           headers: %{"authorization" => ["PRIVATE-HEADER"]}
         }}

      expect(API.Mock, :request, fn _ -> result end)

      log =
        capture_log([level: :info], fn -> assert API.request(path, "PRIVATE-TOKEN") == result end)

      assert event(log)["endpoint"] == endpoint
      assert event(log)["status"] == status
      assert event(log)["error_code"] == 477
      refute log =~ "PRIVATE"
    end
  end

  test "malformed and provider-controlled values cannot enter logs" do
    for body <- [
          "PRIVATE-RAW",
          %{"error_code" => "PRIVATE-ERROR", "error" => "PRIVATE-ERROR"},
          %{
            "access_token" => "PRIVATE",
            "expires_in" => "PRIVATE-EXPIRY",
            "refresh_token" => %{"secret" => "PRIVATE"}
          },
          %{"access_token" => "PRIVATE", "expires_in" => -1},
          %{"access_token" => "PRIVATE", "expires_in" => 999_999_999}
        ] do
      result = {:ok, %Req.Response{status: 200, body: body}}

      log =
        capture_log([level: :info], fn ->
          assert AuthDiagnostics.observe("oauth_exchange", result) == result
        end)

      refute log =~ "PRIVATE"
      assert event(log)["error_code"] == "unclassified"
      assert event(log)["expires_in"] == nil
    end

    result = {:error, RuntimeError.exception("PRIVATE-URL?token=PRIVATE")}

    log =
      capture_log([level: :info], fn ->
        assert AuthDiagnostics.observe("sync", result) == result
      end)

    refute log =~ "PRIVATE"
    assert event(log)["status"] == nil
    assert event(log)["error_code"] == "transport_or_unrecognized_response"
  end

  test "only exact allowlisted endpoint labels and error codes are emitted" do
    result = {:ok, %Req.Response{status: 400, body: %{"error" => "invalid_grant"}}}

    log =
      capture_log([level: :info], fn ->
        assert AuthDiagnostics.observe("oauth_exchange", result) == result
      end)

    assert event(log)["error_code"] == "invalid_grant"

    expect(API.Mock, :request, fn _ -> result end)

    assert capture_log([level: :info], fn ->
             assert API.request("api/v1/sync?token=PRIVATE", "PRIVATE") == result
           end) == ""
  end
end
