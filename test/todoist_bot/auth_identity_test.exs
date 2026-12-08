defmodule TodoistBot.AuthIdentityTest do
  use TodoistBot.DataCase, async: false
  import Mox
  alias TodoistBot.{Capture, Processor, User}
  alias TodoistBot.Telegram.API, as: Telegram
  alias TodoistBot.Todoist.API, as: Todoist

  setup :verify_on_exit!

  setup do
    Application.delete_env(:todoist_bot, :owner_telegram_id)
    on_exit(fn -> Application.delete_env(:todoist_bot, :owner_telegram_id) end)
    :ok
  end

  defp message(text, extra \\ %{}, owner \\ 222) do
    %{
      "update_id" => 1,
      "message" =>
        Map.merge(
          %{
            "message_id" => 1,
            "text" => text,
            "from" => %{"id" => owner, "username" => "updated-profile"},
            "chat" => %{"id" => owner, "type" => "private"}
          },
          extra
        )
    }
  end

  defp user(owner \\ 222) do
    Repo.insert!(%User{
      telegram_id: owner,
      last_chat_id: 0,
      access_token: "synthetic-token-#{owner}",
      auth_state: "#{owner}.state",
      inserted_at: ~U[2020-01-01 00:00:00Z],
      updated_at: ~U[2020-01-01 00:00:00Z]
    })
  end

  defp task_key, do: "#{Capture.namespace()}:222:222:message:1"

  defp sync_success(req) do
    [command] = Jason.decode!(req.options.form[:commands])

    {:ok,
     %Req.Response{
       status: 200,
       body: %{
         "sync_status" => %{command["uuid"] => "ok"},
         "temp_id_mapping" => %{command["temp_id"] => "task-or-comment-id"}
       }
     }}
  end

  for authorized <- [true, false] do
    test "/about identifies this fork and preserves auth, authorized=#{authorized}" do
      assert_about(unquote(authorized))
    end
  end

  defp assert_about(authorized) do
    original = if authorized, do: user(), else: nil
    other = user(333)
    Repo.insert!(%Capture{key: "unrelated", task_id: "keep"})
    expect(Todoist.Mock, :request, 0, fn _ -> flunk("about must not call Todoist") end)

    expect(Telegram.Mock, :request, fn req ->
      assert req.url.path == "bot{token}/sendMessage"
      assert %{chat_id: 222, parse_mode: "Markdown", text: text} = req.options.json
      assert String.starts_with?(text, "*Telegram for Todoist*")
      assert text =~ "This fork is maintained by @dnkmp."
      assert text =~ "https://github.com/monosoftdev/todoist_bot"
      assert text =~ "Upstream: created by @martosaur"
      assert text =~ "https://github.com/martosaur/todoist_bot"
      assert text =~ "not created by, affiliated with, or supported by Doist"
      {:ok, %Req.Response{status: 200}}
    end)

    assert {:ok, _} = Processor.process_message(message("/about"))
    saved = Repo.get!(User, 222)
    assert saved.access_token == if(original, do: original.access_token, else: nil)
    assert saved.auth_code == nil
    if original, do: assert(saved.auth_state == original.auth_state)
    assert Repo.get!(User, 333) == other
    assert [%{key: "unrelated", task_id: "keep"}] = Repo.all(Capture)
  end

  for extra <- [
        %{"forward_origin" => %{"type" => "hidden_user"}},
        %{"document" => %{"file_id" => "file"}, "text" => nil, "caption" => "/about"}
      ] do
    test "non-command about content remains task content: #{inspect(extra)}" do
      user()
      # A task checkpoint skips file work; this test targets command routing only.
      if unquote(Macro.escape(extra))["document"] do
        Repo.insert!(%Capture{key: task_key() <> ":file:1", comment_id: "saved-comment"})
      end

      expect(Todoist.Mock, :request, fn req ->
        [command] = Jason.decode!(req.options.form[:commands])
        assert command["args"]["content"] == "/about"
        sync_success(req)
      end)

      expect(Telegram.Mock, :request, fn req ->
        assert req.options.json.text == "Task added"
        {:ok, %Req.Response{status: 200}}
      end)

      assert {:ok, _} = Processor.process_message(message("/about", unquote(Macro.escape(extra))))
    end
  end

  test "old persisted credentials and independent second user survive profile upsert" do
    original = user()
    other = user(333)

    expect(Todoist.Mock, :request, fn req ->
      assert req.options.auth == {:bearer, original.access_token}
      sync_success(req)
    end)

    expect(Telegram.Mock, :request, fn req ->
      assert req.options.json.text == "Task added"
      {:ok, %Req.Response{status: 200}}
    end)

    assert {:ok, _} = Processor.process_message(message("hello"))
    saved = Repo.get!(User, 222)
    assert saved.access_token == original.access_token
    assert saved.auth_state == original.auth_state
    assert saved.raw["username"] == "updated-profile"
    assert saved.last_chat_id == 222
    assert Repo.get!(User, 333) == other
  end

  for stage <- [:task, :upload, :comment], outcome <- [401, 403, 429, 503, :transport] do
    test "#{stage} #{outcome}: only Todoist 401 clears credentials" do
      assert_error_policy(unquote(stage), unquote(outcome))
    end
  end

  defp assert_error_policy(stage, outcome) do
    original = user()
    other = user(333)

    if stage != :task do
      Repo.insert!(%Capture{key: task_key(), task_id: "existing-task"})
    end

    attachment = %{
      "file_url" => "https://files.todoist.com/synthetic",
      "file_name" => "test.pdf"
    }

    if stage == :comment do
      Repo.insert!(%Capture{key: task_key() <> ":file:1", attachment: attachment})
    end

    expect(Todoist.Mock, :request, fn req ->
      assert req.options.auth == {:bearer, original.access_token}
      assert req.url.path == if(stage == :upload, do: "api/v1/uploads", else: "api/v1/sync")

      if stage != :upload do
        [command] = Jason.decode!(req.options.form[:commands])
        assert command["type"] == if(stage == :task, do: "item_add", else: "note_add")
      end

      if outcome == :transport,
        do: {:error, %Mint.TransportError{reason: :timeout}},
        else: {:ok, %Req.Response{status: outcome}}
    end)

    stub(Telegram.Mock, :request, fn req ->
      case req.url.path do
        "bot{token}/getFile" ->
          {:ok,
           %Req.Response{
             status: 200,
             body: %{"ok" => true, "result" => %{"file_path" => "files/test.pdf"}}
           }}

        "/file/botmytoken/files/test.pdf" ->
          {:ok, %Req.Response{status: 200, body: "bytes"}}

        "bot{token}/sendMessage" ->
          if outcome == 401 do
            assert req.options.json.text =~ "authenticate you again"
            assert req.options.json.reply_markup.inline_keyboard != []
          else
            refute Map.has_key?(req.options.json, :reply_markup)
            refute req.options.json.text =~ "Task added"
          end

          {:ok, %Req.Response{status: 200}}
      end
    end)

    extra = if stage == :task, do: %{}, else: %{"document" => %{"file_id" => "file"}}
    assert {:ok, _} = Processor.process_message(message("test", extra))
    saved = Repo.get!(User, 222)
    assert saved.access_token == if(outcome == 401, do: nil, else: original.access_token)
    assert saved.auth_state == original.auth_state
    assert Repo.get!(User, 333) == other
    if stage != :task, do: assert(Repo.get!(Capture, task_key()).task_id == "existing-task")

    if stage == :comment,
      do: assert(Repo.get!(Capture, task_key() <> ":file:1").attachment == attachment)
  end

  test "missing token with no pending auth code prompts without contacting Todoist" do
    expect(Todoist.Mock, :request, 0, fn _ -> flunk("no token to submit") end)

    expect(Telegram.Mock, :request, fn req ->
      assert req.options.json.text == "Please authorize this bot to access your account"
      {:ok, %Req.Response{status: 200}}
    end)

    assert {:ok, _} = Processor.process_message(message("hello"))
  end
end
