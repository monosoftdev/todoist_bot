# Offline fresh-VM persistence probe. Run twice with the same new AUTH_PROBE_DIR:
# MIX_ENV=test mix run --no-start scripts/auth_persistence_probe.exs seed
# MIX_ENV=test mix run --no-start scripts/auth_persistence_probe.exs verify
# This does not exercise Railway storage or serverless wake-up.
if Mix.env() != :test, do: raise("This offline probe requires MIX_ENV=test")
[phase] = System.argv()
true = phase in ["seed", "verify"]
dir = System.fetch_env!("AUTH_PROBE_DIR") |> Path.expand()
# A dedicated directory avoids accidentally opening a real deployment database.
true = File.dir?(dir)
path = Path.join(dir, "synthetic-auth-probe.db")
if phase == "seed" and File.exists?(path), do: raise("Seed requires a new probe database")
if phase == "verify" and not File.exists?(path), do: raise("Seed database missing")

Application.load(:todoist_bot)

Application.put_env(:todoist_bot, TodoistBot.Repo,
  database: path,
  pool: DBConnection.ConnectionPool,
  pool_size: 1,
  log: false
)

Application.put_env(:todoist_bot, :app_port, 0)
# Test builds explicitly exclude inbox/poller/webhook workers.
[] = TodoistBot.Application.children()
{:ok, _} = Application.ensure_all_started(:todoist_bot)
alias TodoistBot.{Repo, User, Processor}

if phase == "seed" do
  for id <- [222, 333] do
    Repo.insert!(%User{
      telegram_id: id,
      access_token: "synthetic-persisted-#{id}",
      auth_state: "#{id}.synthetic-state",
      inserted_at: ~U[2020-01-01 00:00:00Z],
      updated_at: ~U[2020-01-01 00:00:00Z]
    })
  end
else
  Mox.stub(TodoistBot.Telegram.API.Mock, :request, fn req ->
    "Task added" = req.options.json.text
    {:ok, %Req.Response{status: 200}}
  end)

  Mox.stub(TodoistBot.Todoist.API.Mock, :request, fn req ->
    [command] = Jason.decode!(req.options.form[:commands])
    "synthetic task " <> owner = command["args"]["content"]
    {:bearer, token} = req.options.auth
    true = token == "synthetic-persisted-#{owner}"

    {:ok,
     %Req.Response{
       status: 200,
       body: %{
         "sync_status" => %{command["uuid"] => "ok"},
         "temp_id_mapping" => %{command["temp_id"] => "synthetic-task"}
       }
     }}
  end)

  for id <- [222, 333] do
    original = Repo.get!(User, id)
    true = original.access_token == "synthetic-persisted-#{id}"

    {:ok, _} =
      Processor.process_message(%{
        "update_id" => id,
        "message" => %{
          "message_id" => id,
          "text" => "synthetic task #{id}",
          "from" => %{"id" => id},
          "chat" => %{"id" => id, "type" => "private"}
        }
      })

    true = Repo.get!(User, id).access_token == original.access_token
    true = Repo.get!(User, id).auth_state == original.auth_state
  end
end

Application.stop(:todoist_bot)
IO.puts("OFFLINE AUTH PERSISTENCE #{phase}: passed; synthetic SQLite, provider adapters mocked")
