defmodule Kiva.AI do
  @moduledoc """
  AI dialogue persistence: conversations, messages, tool calls, and action
  previews. Every chat session is one conversation; every GraphQL read or command
  preview/execute the assistant performs is recorded for admin reconstruction.
  """
  import Ecto.Query, warn: false
  alias Kiva.Repo
  alias Kiva.AI.{Conversation, Message, ToolCall, ActionPreview}

  def start_conversation(attrs) do
    %Conversation{}
    |> Conversation.changeset(Map.new(attrs))
    |> Repo.insert!()
  end

  def get_conversation!(id), do: Repo.get!(Conversation, id) |> Repo.preload(:messages)

  def add_message(conversation_id, role, content, mode \\ nil, metadata \\ %{}) do
    %Message{}
    |> Message.changeset(%{
      ai_conversation_id: conversation_id,
      role: role,
      content: content,
      mode: mode,
      metadata: metadata
    })
    |> Repo.insert!()
  end

  def record_tool_call(conversation_id, attrs) do
    %ToolCall{}
    |> ToolCall.changeset(Map.put(Map.new(attrs), :ai_conversation_id, conversation_id))
    |> Repo.insert!()
  end

  def create_action_preview(conversation_id, attrs) do
    %ActionPreview{}
    |> ActionPreview.changeset(Map.put(Map.new(attrs), :ai_conversation_id, conversation_id))
    |> Repo.insert!()
  end

  def get_action_preview!(id), do: Repo.get!(ActionPreview, id)

  @doc "Consume one proposal. A retry reads the receipt committed with the first execution."
  def confirm_preview(conversation_id, actor, id),
    do: decide(conversation_id, actor, id, :confirm)

  def cancel_preview(conversation_id, actor, id),
    do: decide(conversation_id, actor, id, :cancel)

  defp decide(conversation_id, actor, id, decision) do
    {:ok, result} =
      Repo.transaction(fn ->
        row =
          Repo.one(
            from p in ActionPreview,
              join: c in Conversation,
              on: c.id == p.ai_conversation_id,
              where: p.id == ^id and c.id == ^conversation_id,
              select: {p, c.user_id, c.actor_role},
              lock: "FOR UPDATE"
          )

        owner = actor && actor.id
        role = if actor, do: actor.role, else: "public"

        case row do
          {preview, ^owner, ^role} -> apply_decision(preview, actor, decision)
          _ -> {:error, :preview_unavailable}
        end
      end)

    result
  end

  defp apply_decision(%{executed_at: at, preview: %{"receipt" => receipt}}, _, :confirm)
       when not is_nil(at), do: {:ok, receipt}

  defp apply_decision(%{executed_at: at}, _, _) when not is_nil(at),
    do: {:error, :preview_unavailable}

  defp apply_decision(%{preview: %{"closed" => true}}, _, _),
    do: {:error, :preview_unavailable}

  defp apply_decision(p, _, :cancel) do
    save_decision(p, %{preview: Map.merge(p.preview, %{"closed" => true, "cancelled" => true})})
    :ok
  end

  defp apply_decision(p, actor, :confirm) do
    case Kiva.Commands.execute(p.command_key, actor, p.preview["params"] || %{}) do
      {:ok, result} ->
        receipt = Map.new(result, fn {key, value} -> {to_string(key), value} end)
        time = now()

        save_decision(p, %{
          confirmed_at: time,
          executed_at: time,
          preview: Map.put(p.preview, "receipt", receipt)
        })

        {:ok, receipt}

      {:error, _} = failure ->
        save_decision(p, %{confirmed_at: now(), preview: Map.put(p.preview, "closed", true)})
        failure
    end
  end

  defp save_decision(p, changes), do: p |> ActionPreview.changeset(changes) |> Repo.update!()

  def list_tool_calls(conversation_id) do
    Repo.all(
      from t in ToolCall, where: t.ai_conversation_id == ^conversation_id, order_by: t.inserted_at
    )
  end

  @doc "Recent AI tool calls across all conversations (for the admin inspector)."
  def recent_tool_calls(limit \\ 25) do
    Repo.all(from t in ToolCall, order_by: [desc: t.inserted_at], limit: ^limit)
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
