defmodule Kiva.Provenance do
  @moduledoc """
  Append-only listing authenticity trail: who produced, transformed, reviewed,
  and re-scoped every artifact behind a loan listing (photos, consent, identity,
  site visits, story, translations, listing decisions).

  Deliberately exposes no update or delete — a correction is a new event
  referencing the corrected one in `details.correction_of`. Historical demo
  trails are fabricated by `priv/repo/seeds_provenance.exs`; live events ride
  existing command side effects (see `record_side_effect/1`).
  """
  import Ecto.Query, warn: false
  require Logger
  alias Kiva.Repo
  alias Kiva.Provenance.Event

  def record(attrs), do: %Event{} |> Event.changeset(attrs) |> Repo.insert()

  def record!(attrs), do: %Event{} |> Event.changeset(attrs) |> Repo.insert!()

  @doc """
  Best-effort write used inside command side effects: a provenance failure logs
  and never fails the owning command.

  The JSON payload fields (`tool`, `location`, `details`) are sanitized first:
  losing an event is worse than storing a lossy value, so leaves Jason cannot
  encode (PIDs, refs, tuples, functions, raw binaries…) become their `inspect`
  strings instead of raising inside the insert and dropping the event.
  `record/1` and `record!/1` do not sanitize: strict writers (seeds, the
  fabricator) should fail loudly on a malformed payload, not persist noise.
  """
  def record_side_effect(attrs) do
    case record(sanitize_json_fields(attrs)) do
      {:ok, event} ->
        {:ok, event}

      {:error, changeset} ->
        Logger.warning("provenance side-effect write failed: #{inspect(changeset.errors)}")
        :error
    end
  rescue
    # Best-effort by contract: a DB outage or unexpected raise must never fail
    # the owning command (policy live_events_ride_commands).
    e ->
      Logger.warning("provenance side-effect write raised: #{Exception.message(e)}")
      :error
  end

  # Ecto casts :map fields without looking inside them, so a non-encodable
  # leaf surfaces only as a raise deep in the DB driver at insert time. These
  # walk the three JSON columns and stringify such leaves. See the note on
  # record_side_effect/1 for why (and where) this applies.
  defp sanitize_json_fields(attrs) when is_map(attrs) and not is_struct(attrs) do
    Enum.reduce([:tool, :location, :details], attrs, fn field, acc ->
      acc
      |> Map.replace_lazy(field, &json_safe_field/1)
      |> Map.replace_lazy(Atom.to_string(field), &json_safe_field/1)
    end)
  end

  defp sanitize_json_fields(attrs), do: attrs

  # Structural pass first (keeps shape and readability), then a verifying
  # encode: a value can survive the walk yet still fail — e.g. a struct whose
  # derived encoder raises on a nested unloaded association — and then the
  # whole field collapses to %{"unencodable" => inspect string} rather than
  # losing the event. The rescue matters: Jason.encode/1 returns {:error, _}
  # only for EncodeError and Protocol.UndefinedError; an encoder impl that
  # raises anything else (Ecto's NotLoaded/Metadata impls raise RuntimeError)
  # propagates as an exception instead.
  defp json_safe_field(original) do
    sanitized = json_safe(original)

    case Jason.encode(sanitized) do
      {:ok, _} -> sanitized
      {:error, _} -> unencodable(sanitized)
    end
  rescue
    _ -> unencodable(original)
  end

  # The collapse value must still cast into a :map column — a bare string
  # would flip the failure to a changeset rejection and lose the event anyway.
  defp unencodable(value), do: %{"unencodable" => inspect(value)}

  defp json_safe(term) when is_binary(term) do
    if String.valid?(term), do: term, else: inspect(term)
  end

  defp json_safe(term) when is_number(term) or is_atom(term), do: term

  defp json_safe(term)
       when is_pid(term) or is_reference(term) or is_port(term) or is_function(term),
       do: inspect(term)

  # JSON has no tuples; encode as a list.
  defp json_safe(term) when is_tuple(term), do: term |> Tuple.to_list() |> json_safe()

  defp json_safe(list) when is_list(list), do: safe_list(list)

  # Ecto ships Jason impls for these two that raise by design; their inspect
  # form is the useful trail value.
  defp json_safe(%Ecto.Association.NotLoaded{} = term), do: inspect(term)
  defp json_safe(%Ecto.Schema.Metadata{} = term), do: inspect(term)

  defp json_safe(%_{} = struct) do
    # Structs with a real encoder (DateTime, Decimal, @derive…) pass through;
    # the rest would hit Jason's raising Any fallback, so they become strings.
    case Jason.Encoder.impl_for(struct) do
      Jason.Encoder.Any -> inspect(struct)
      _impl -> struct
    end
  end

  defp json_safe(term) when is_map(term),
    do: Map.new(term, fn {k, v} -> {json_safe_key(k), json_safe(v)} end)

  defp json_safe(term), do: inspect(term)

  # Object keys: Jason stringifies binaries/atoms/numbers itself; anything
  # else (a PID key, a tuple key…) has no String.Chars impl and would raise.
  defp json_safe_key(k) when is_binary(k) do
    if String.valid?(k), do: k, else: inspect(k)
  end

  defp json_safe_key(k) when is_atom(k) or is_number(k), do: k
  defp json_safe_key(k), do: inspect(k)

  # A hand-rolled walk because improper lists ([1 | 2]) crash Enum.map and
  # JSON has no cons cells — the improper tail becomes a final element.
  defp safe_list([]), do: []
  defp safe_list([h | t]) when is_list(t), do: [json_safe(h) | safe_list(t)]
  defp safe_list([h | t]), do: [json_safe(h), json_safe(t)]

  @doc """
  Demo-only: make sure a listing has its fabricated history before reading it.
  Lazy materialization (advisory-locked) — see `Kiva.Provenance.Fabricator`.
  Best-effort: a fabrication failure logs and returns :error rather than raising
  into the reading surface.
  """
  def ensure_fabricated(loan_id) do
    Kiva.Provenance.Fabricator.ensure!(loan_id)
    :ok
  rescue
    e ->
      Logger.warning("provenance fabrication failed for loan #{loan_id}: #{Exception.message(e)}")
      :error
  end

  @doc "Every event for a listing, oldest first (stable id tie-break)."
  def timeline(loan_id) do
    Repo.all(
      from e in Event,
        where: e.loan_id == ^loan_id,
        order_by: [asc: e.occurred_at, asc: e.id]
    )
  end

  @doc """
  Derivation-chain verdict per event id over a timeline (ordered as returned by
  `timeline/1`): `:origin` (no source hash), `:linked` (source hash matches an
  earlier event's content hash), or `:broken`.
  """
  def chain_status(events) do
    {statuses, _seen} =
      Enum.reduce(events, {%{}, MapSet.new()}, fn e, {acc, seen} ->
        status =
          cond do
            is_nil(e.source_hash) -> :origin
            MapSet.member?(seen, e.source_hash) -> :linked
            true -> :broken
          end

        seen = if e.content_hash, do: MapSet.put(seen, e.content_hash), else: seen
        {Map.put(acc, e.id, status), seen}
      end)

    statuses
  end

  @doc """
  Audience ladder over a list of events. Staff/admin see everything; partners
  see partner/lender/public; lenders see lender/public; everyone else public.
  Only the staff surface renders provenance today — this exists so opening
  visibility later is a policy change, not a data change.
  """
  def visible_events(events, role) when role in ["staff", "admin"], do: events

  def visible_events(events, "partner"),
    do: Enum.filter(events, &(&1.visibility in ["partner", "lender", "public"]))

  def visible_events(events, "lender"),
    do: Enum.filter(events, &(&1.visibility in ["lender", "public"]))

  def visible_events(events, _role), do: Enum.filter(events, &(&1.visibility == "public"))

  @doc "Lowercase hex sha256 of a binary; nil-safe."
  def sha(nil), do: nil

  def sha(text) when is_binary(text),
    do: :crypto.hash(:sha256, text) |> Base.encode16(case: :lower)
end
