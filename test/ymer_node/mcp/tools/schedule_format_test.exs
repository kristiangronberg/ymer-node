defmodule YmerNode.Mcp.Tools.ScheduleFormatTest do
  use ExUnit.Case, async: true

  alias YmerNode.Mcp.Tools.ScheduleFormat

  doctest ScheduleFormat

  @timing %{
    name: "morning-report",
    cron_expression: "0 7 * * *",
    state: "expired",
    ends_at: "2026-12-01T07:00:00+02:00",
    next_firing: nil,
    last_run: nil
  }

  describe "entry/1" do
    test "gives a script's schedule its id and its script's" do
      entry = Map.merge(@timing, %{script: "hex", action: "package", args: %{"name" => "ecto"}})

      assert ScheduleFormat.entry(entry) == %{
               id: "morning-report",
               script_id: "hex",
               action: "package",
               args: %{"name" => "ecto"},
               cron_expression: "0 7 * * *",
               state: "expired",
               ends_at: "2026-12-01T07:00:00+02:00",
               next_firing: nil,
               last_run: nil
             }
    end

    test "gives a watch its id and its reference's, and no script's" do
      rendered =
        ScheduleFormat.entry(Map.merge(@timing, %{name: "reference-7", watch: %{reference: 7}}))

      assert rendered.id == "reference-7"
      assert rendered.watch == %{reference_id: 7}
      refute Map.has_key?(rendered, :script_id)
      refute Map.has_key?(rendered, :name)
    end
  end
end
