defmodule YmerNode.Mcp.NamingRuleTest do
  @moduledoc """
  The naming rule of `YmerNode` § The MCP surface, held on every mounted tool.

  The inputs are read off the schemas: pure, over `YmerNode.Mcp.tools/0`. The
  answers are read off the wire: each row of `@rows` calls one action through the
  tool's own `run/2`, as a client does, and the decoded answer is walked for the
  fixtures' ids. An id found as a value sits under one of its own entity's
  `@id_keys` or one of `@exceptions`. A row also names the fixtures its answer has
  to give back and the calls its hints and recipes hand on, so an answer that
  stopped carrying either fails instead of passing unread, and a mounted action
  with no row fails.

  The fixtures are a script that declares a library and claims a host, the
  library, a schedule of the script and a reference on the host. Their ids occur
  nowhere else in an answer — the reference's is set by hand, since a small
  generated one would match counts and offsets — and the script keeps them out of
  what it answers itself, which is its own data and not the node's.

  Both databases' sandboxes are owned here, so the module is not async. The rows
  that take or restore a backup run outside the notebook's sandbox, against a
  backup directory of their own: a `VACUUM` refuses a transaction, and a restore
  restarts the notebook repo.
  """
  use YmerNode.DataCase

  alias Ecto.Adapters.SQL.Sandbox
  alias Wymcp.Testing
  alias YmerNode.Mcp.Tools.{Messages, Notebook, References, Schedules, ScriptAuthor, Scripts}
  alias YmerNode.Notebook.Backup
  alias YmerNode.Notebook.Repo, as: NotebookRepo
  alias YmerNode.References.Cache
  alias YmerNode.References.Reference
  alias YmerNode.Scripts.Compiler

  @reference_id 734_501
  @host "naming.example.test"

  # {tool, action, the fixture the call is about, the fixtures its answer gives
  # back, the calls it hands its caller}
  @rows [
    {Messages, :send, nil, [], []},
    {Messages, :check, nil, [], []},
    {Messages, :read, nil, [], []},
    {Notebook, :execute, nil, [], ["notebook query", "notebook tables"]},
    {Notebook, :query, nil, [], []},
    {Notebook, :tables, nil, [], []},
    {Notebook, :schema, nil, [], []},
    {Notebook, :create, nil, [], ["notebook list"]},
    {Notebook, :list, nil, [:backup], []},
    {Notebook, :restore, nil, [:backup], []},
    {References, :find, nil, [:reference, :script], ["scripts run"]},
    {References, :add, nil, [:script], ["references get", "scripts run"]},
    {References, :get, nil, [:reference, :script], ["scripts run"]},
    {References, :update, nil, [:reference, :script], ["references get", "scripts run"]},
    {References, :remove, nil, [], []},
    {References, :list, nil, [:reference, :script], ["scripts run"]},
    {References, :read, nil, [:reference], []},
    {References, :refresh, nil, [:reference], []},
    {References, :watch, nil, [:reference, :watch], []},
    {References, :unwatch, nil, [:watch], []},
    {Schedules, :add, nil, [:schedule, :script], []},
    {Schedules, :list, nil, [:schedule, :script, :reference, :watch], []},
    {Schedules, :update, nil, [:schedule, :script], []},
    {Schedules, :remove, nil, [:schedule], []},
    {ScriptAuthor, :check, nil, [:script], []},
    {ScriptAuthor, :create, nil, [:script, :library], ["scripts describe"]},
    {ScriptAuthor, :update, nil, [:script, :library], ["scripts describe"]},
    {ScriptAuthor, :accept, nil, [:script, :library], ["scripts describe"]},
    {ScriptAuthor, :remove, nil, [:script, :schedule], []},
    {Scripts, :list, nil, [:script, :library], []},
    {Scripts, :describe, :script, [:script, :library], ["scripts run"]},
    {Scripts, :describe, :library, [:library, :script], []},
    {Scripts, :guide, nil, [], []},
    {Scripts, :info, nil, [], []},
    {Scripts, :browser, nil, [], []},
    {Scripts, :run, nil, [:script], []}
  ]

  # A value named by what happened to it, or by what it is: what a removal took,
  # what a restore put back and the backup it took first, the script a
  # reference's source derives from, and the schedules a script's removal took.
  @exceptions ~w(removed restored safety_backup source schedules)

  # The keys an answer gives each entity's id under: `id`, or the name a reference
  # to it takes. A library is a row of the script collection, and a watch is a
  # schedule.
  @id_keys %{
    script: ~w(id script_id),
    library: ~w(id script_id),
    schedule: ~w(id schedule_id),
    watch: ~w(id schedule_id),
    reference: ~w(id reference_id),
    backup: ~w(id backup_id)
  }

  # Each mounted tool's own entity, as a reference to it is named: the name its
  # own actions never give the entity they act on. The notebook and messages
  # tools act on no stored entity the rule reaches.
  @own_entity_ids %{
    "messages" => nil,
    "notebook" => nil,
    "references" => "reference_id",
    "schedules" => "schedule_id",
    "script_author" => "script_id",
    "scripts" => "script_id"
  }

  # Hint contexts no success answer carries: a restore that failed recoverably.
  @failure_contexts [
    {Notebook, :restore, %{recover: "2026-08-30-12-00-00"}},
    {Notebook, :restore, %{retry: "2026-08-30-12-00-00"}}
  ]

  describe "the inputs" do
    test "every mounted tool names its own entity" do
      assert Enum.sort(Map.keys(@own_entity_ids)) ==
               Enum.sort(Enum.map(YmerNode.Mcp.tools(), & &1.name()))
    end

    test "no action names its own entity by an <entity>_id, at the top level or in items" do
      for tool <- YmerNode.Mcp.tools(),
          own = @own_entity_ids[tool.name()],
          {action, %{properties: properties}} <- tool.actions() do
        items = get_in(properties, ["items", "items", "properties"]) || %{}

        refute Map.has_key?(properties, own), "#{tool.name()} #{action}: #{own}"
        refute Map.has_key?(items, own), "#{tool.name()} #{action}: items #{own}"
      end
    end

    test "no property at any depth is named query" do
      for tool <- YmerNode.Mcp.tools(), {action, %{properties: properties}} <- tool.actions() do
        refute "query" in property_names(properties), "#{tool.name()} #{action}"
      end
    end

    test "the text filter is q" do
      assert Map.has_key?(References.actions().find.properties, "q")
    end
  end

  describe "the answers" do
    setup context do
      if context[:row], do: {:ok, ids: fixtures!()}, else: :ok
    end

    test "every mounted action has a row" do
      mounted =
        for tool <- YmerNode.Mcp.tools(), action <- Map.keys(tool.actions()), do: {tool, action}

      rows = for {tool, action, _about, _echoes, _calls} <- @rows, do: {tool, action}

      assert Enum.sort(mounted) == rows |> Enum.uniq() |> Enum.sort()
    end

    for {tool, action, about, echoes, calls} <- @rows do
      @tag row: true
      test "#{tool.name()} #{action}#{about && " of a #{about}"} gives each id under the name an input takes",
           %{ids: ids} do
        {tool, action, about, echoes, calls} =
          {unquote(tool), unquote(action), unquote(about), unquote(echoes), unquote(calls)}

        {answer, ids} = answer!(tool, action, about, ids)
        found = known_values(answer, ids)

        assert Enum.sort(Enum.uniq(Enum.map(found, &elem(&1, 0)))) == Enum.sort(echoes)

        for {entity, key} <- found do
          assert key in @id_keys[entity] or key in @exceptions,
                 "#{tool.name()} #{action} answers a #{entity} as #{inspect(key)}"
        end

        handed_on = calls(answer)
        names = for {name, called, _data} <- handed_on, uniq: true, do: "#{name} #{called}"

        assert Enum.sort(names) == calls
        for call <- handed_on, do: assert_call(call)
      end
    end
  end

  describe "the hints" do
    test "of a restore that failed send what their action declares" do
      for {tool, action, context} <- @failure_contexts do
        assert [hint] = tool.hints(action, context)
        assert_call({hint.tool, hint.action, stringify(hint.example.data)})
      end
    end
  end

  # ─── Calling ────────────────────────────────────────────────────────

  defp answer!(Notebook, action, _about, ids) when action in [:create, :list, :restore] do
    backup = backup!()
    ids = Map.put(ids, :backup, backup)
    data = if action == :restore, do: %{"id" => backup}, else: %{}
    answer = Sandbox.unboxed_run(NotebookRepo, fn -> call!(Notebook, action, data) end)
    Sandbox.mode(NotebookRepo, :manual)
    {answer, ids}
  end

  defp answer!(Notebook, action, _about, ids) do
    owner = Sandbox.start_owner!(NotebookRepo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    call!(Notebook, :execute, %{"sql" => "CREATE TABLE naming (id INTEGER PRIMARY KEY)"})
    {call!(Notebook, action, data(Notebook, action, nil, ids)), ids}
  end

  defp answer!(tool, action, about, ids) do
    prepare(tool, action, ids)
    {call!(tool, action, data(tool, action, about, ids)), ids}
  end

  defp call!(tool, action, data) do
    arguments = %{"action" => Atom.to_string(action), "data" => data}

    assert {:ok, content} = Testing.run_tool(tool, Testing.build_context(), arguments)
    Testing.unwrap_json(content)
  end

  defp prepare(Scripts, :browser, _ids),
    do: Req.Test.stub(YmerNode.Script.Context, &Req.Test.transport_error(&1, :econnrefused))

  defp prepare(References, :unwatch, ids), do: call!(References, :watch, watch(ids))
  defp prepare(Schedules, :list, ids), do: call!(References, :watch, watch(ids))
  defp prepare(Schedules, :add, ids), do: call!(Schedules, :remove, %{"id" => ids.schedule})

  defp prepare(ScriptAuthor, :create, ids),
    do: call!(ScriptAuthor, :remove, %{"id" => ids.script})

  defp prepare(_tool, _action, _ids), do: :ok

  defp data(Messages, :send, _about, ids),
    do: Map.put(data(Messages, :check, nil, ids), "body", "hi")

  defp data(Messages, :check, _about, _ids), do: %{"as" => "naming-dev", "thread" => "naming"}
  defp data(Messages, :read, _about, _ids), do: %{"thread" => "naming"}

  defp data(Notebook, :execute, _about, _ids),
    do: %{"sql" => "INSERT INTO naming (id) VALUES (1)"}

  defp data(Notebook, :query, _about, _ids), do: %{"sql" => "SELECT id FROM naming"}
  defp data(Notebook, :tables, _about, _ids), do: %{}
  defp data(Notebook, :schema, _about, _ids), do: %{"table" => "naming"}
  defp data(References, :find, _about, _ids), do: %{"q" => "naming"}

  defp data(References, :add, _about, _ids),
    do: %{"title" => "Another page", "uri" => "https://#{@host}/other"}

  defp data(References, :update, _about, ids),
    do: %{"id" => ids.reference, "title" => "A page renamed"}

  defp data(References, :list, _about, _ids), do: %{}
  defp data(References, :watch, _about, ids), do: watch(ids)
  defp data(References, _action, _about, ids), do: %{"id" => ids.reference}

  defp data(Schedules, :add, _about, ids) do
    %{
      "id" => ids.schedule,
      "script_id" => ids.script,
      "action" => "ping",
      "cron_expression" => "@daily"
    }
  end

  defp data(Schedules, :list, _about, _ids), do: %{}
  defp data(Schedules, _action, _about, ids), do: %{"id" => ids.schedule}

  defp data(ScriptAuthor, action, _about, ids) when action in [:check, :create],
    do: %{"code" => ids.code}

  defp data(ScriptAuthor, :update, _about, ids), do: %{"id" => ids.script, "code" => ids.code}
  defp data(ScriptAuthor, _action, _about, ids), do: %{"id" => ids.script}
  defp data(Scripts, :describe, about, ids), do: %{"id" => ids[about], "code" => true}
  defp data(Scripts, :info, _about, _ids), do: %{"name" => "saxy"}
  defp data(Scripts, :run, _about, ids), do: %{"id" => ids.script, "action" => "ping"}
  defp data(Scripts, _action, _about, _ids), do: %{}

  defp watch(ids),
    do: %{"id" => ids.reference, "cadence_minutes" => 15, "lifetime_hours" => 1}

  # ─── Walking ────────────────────────────────────────────────────────

  # Every place a known id stands as a value, as {fixture, key}; a list's
  # elements stand under the list's own key.
  defp known_values(answer, ids) do
    known = for {entity, id} <- Map.delete(ids, :code), into: %{}, do: {id, entity}

    for {key, value} <- leaves(answer, nil), entity = known[value], do: {entity, key}
  end

  defp leaves(map, _key) when is_map(map),
    do: Enum.flat_map(map, fn {key, value} -> leaves(value, key) end)

  defp leaves(list, key) when is_list(list), do: Enum.flat_map(list, &leaves(&1, key))
  defp leaves(value, key), do: [{key, value}]

  # Every call an answer hands its caller: the hints that carry an example, and
  # the fetch recipes.
  defp calls(%{"tool" => tool, "action" => action, "example" => %{"data" => data}}),
    do: [{tool, action, data}]

  defp calls(%{"tool" => tool, "action" => action, "params" => data}), do: [{tool, action, data}]
  defp calls(map) when is_map(map), do: map |> Map.values() |> Enum.flat_map(&calls/1)
  defp calls(list) when is_list(list), do: Enum.flat_map(list, &calls/1)
  defp calls(_value), do: []

  # Keys only: an example's values stand for what the caller fills in.
  defp assert_call({tool, action, data}) do
    module = Enum.find(YmerNode.Mcp.tools(), &(&1.name() == tool))
    assert module, "no mounted tool is named #{tool}"

    {_name, schema} =
      Enum.find(module.actions(), {nil, nil}, fn {name, _schema} ->
        Atom.to_string(name) == action
      end)

    assert schema, "#{tool} has no action #{action}"
    assert Map.keys(data) -- Map.keys(schema.properties) == [], "#{tool} #{action}"
    assert schema.required -- Map.keys(data) == [], "#{tool} #{action}"
  end

  defp stringify(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)

  defp property_names(%{} = properties) do
    Enum.flat_map(properties, fn {name, schema} -> [name | nested_names(schema)] end)
  end

  defp nested_names(%{"properties" => properties} = schema),
    do: property_names(properties) ++ nested_names(Map.delete(schema, "properties"))

  defp nested_names(schema) when is_map(schema),
    do: schema |> Map.values() |> Enum.flat_map(&nested_names/1)

  defp nested_names(list) when is_list(list), do: Enum.flat_map(list, &nested_names/1)
  defp nested_names(_value), do: []

  # ─── Fixtures ───────────────────────────────────────────────────────

  defp fixtures! do
    number = System.unique_integer([:positive])
    library = "NamingLibrary#{number}"
    script = "NamingScript#{number}"
    code = script_code(script, Macro.underscore(library))

    on_exit(fn ->
      Compiler.purge(Module.concat(["Script", script]))
      Compiler.purge(Module.concat(["Library", library]))
    end)

    cache_dir!()

    assert {:ok, _library} = YmerNode.Scripts.create(library_code(library))
    assert {:ok, _script} = YmerNode.Scripts.create(code)

    Repo.insert!(%Reference{
      id: @reference_id,
      title: "A page on naming",
      uri: "https://#{@host}/page",
      fragment: "",
      tags: []
    })

    schedule = "naming-schedule-#{number}"

    assert {:ok, _entry} =
             YmerNode.Schedules.add(%{
               name: schedule,
               script: Macro.underscore(script),
               action: "ping",
               cron_expression: "@daily"
             })

    %{
      script: Macro.underscore(script),
      library: Macro.underscore(library),
      schedule: schedule,
      reference: @reference_id,
      watch: "reference-#{@reference_id}",
      code: code
    }
  end

  defp cache_dir! do
    File.mkdir_p!(Cache.dir())

    on_exit(fn ->
      for name <- File.ls!(Cache.dir()), do: File.rm(Path.join(Cache.dir(), name))
    end)
  end

  # A backup taken in a directory of the case's own, partitioned as the databases
  # are since the tmp directory is every run's, with the notebook's sandbox mode
  # put back after a restore has restarted its repo.
  defp backup! do
    run = "#{System.get_env("MIX_TEST_PARTITION")}_#{System.unique_integer([:positive])}"
    directory = Path.join(System.tmp_dir!(), "naming_#{run}")
    previous = Application.get_env(:ymer_node, Backup)
    Application.put_env(:ymer_node, Backup, directory: directory, retain: 5)

    on_exit(fn ->
      Application.put_env(:ymer_node, Backup, previous)
      Sandbox.mode(NotebookRepo, :manual)
      File.rm_rf!(directory)
    end)

    {:ok, entry} = Sandbox.unboxed_run(NotebookRepo, fn -> Backup.create() end)
    entry.id
  end

  defp library_code(segment) do
    """
    defmodule Library.#{segment} do
      use YmerNode.Library

      @impl true
      def description, do: "shared naming code"

      @impl true
      def version, do: "1.0.0"

      @doc "Answers what it is handed."
      def echo(value), do: value
    end
    """
  end

  defp script_code(segment, library) do
    """
    defmodule Script.#{segment} do
      use YmerNode.Script

      @impl true
      def description, do: "answers pages on naming"

      @impl true
      def version, do: "1.0.0"

      @impl true
      def actions do
        %{
          fetch: %{
            description: "one page",
            properties: %{"url" => %{"type" => "string"}},
            required: ["url"],
            write: false
          },
          ping: %{description: "answers", properties: %{}, write: false}
        }
      end

      @impl true
      def declarations do
        %{
          hosts: ["#{@host}"],
          url_action: :fetch,
          secrets: [],
          cache: :file,
          libraries: %{"#{library}" => "~> 1.0"}
        }
      end

      @impl true
      def run(:ping, _args, _context), do: {:ok, %{"pong" => true}}

      def run(:fetch, %{"cache_path" => path}, _context) do
        File.write!(path, "# A page")
        {:ok, %{"format" => "text/plain"}}
      end
    end
    """
  end
end
