defmodule YmerNode.Mcp.Tools.ScheduleFormat do
  @moduledoc """
  Response shaping for a schedule, wherever a tool answers one — every action of
  `YmerNode.Mcp.Tools.Schedules` that lists or writes, and `watch` of
  `YmerNode.Mcp.Tools.References`.

  A sibling of `YmerNode.Mcp.Tools.Helpers` for the reason
  `YmerNode.Mcp.Tools.ScriptFormat` is one: two tools answer the same entry, and
  no tool in this node reaches into another tool's namespace.

  It holds the wire's names and nothing else. `YmerNode.Schedules` answers one
  shape to every reader — the operator CLI and a carrying application among them
  — and what the naming rule (`YmerNode` § The MCP surface) asks of an answer is
  this module's alone. A nil stays: `next_firing` and `last_run` say "none" by
  being nil.
  """

  @doc """
  One entry of `YmerNode.Schedules.list/0` as the wire carries it: its name as
  `id`, its script's as `script_id` and, for a watch, its reference's as
  `watch.reference_id`.

  ## Examples

      iex> YmerNode.Mcp.Tools.ScheduleFormat.entry(%{name: "nightly", script: "hex"})
      %{id: "nightly", script_id: "hex"}

      iex> YmerNode.Mcp.Tools.ScheduleFormat.entry(%{name: "reference-7", watch: %{reference: 7}})
      %{id: "reference-7", watch: %{reference_id: 7}}

  """
  def entry(%{name: name, watch: %{reference: reference}} = entry) do
    entry
    |> Map.delete(:name)
    |> Map.merge(%{id: name, watch: %{reference_id: reference}})
  end

  def entry(%{name: name, script: script} = entry) do
    entry
    |> Map.drop([:name, :script])
    |> Map.merge(%{id: name, script_id: script})
  end
end
