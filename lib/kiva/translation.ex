defmodule Kiva.Translation do
  @moduledoc """
  Translation lifecycle + a **mock** machine translator (no external vendor in
  v1). The important parts are the state machine and the review trail:

      draft -> source_submitted -> machine_translated -> needs_review
            -> approved -> published -> (stale when source changes)

  Machine output is never treated as approved content — it is displayed with a
  clear "machine / needs review" state until a human approves it (Phase 7).
  """
  import Ecto.Query, warn: false
  alias Kiva.Repo
  alias Kiva.Localization.TranslationRequest
  alias Kiva.LoanApplications
  alias Kiva.Lending.{Loan, LoanLc, LoanCorrection}

  @mock_model "mock-mt-v0"

  @doc "The mock machine-translation model id stamped on generated rows."
  def mock_model, do: @mock_model

  @doc """
  Mock-translate `text` from `from` into `to`. Deterministic and visibly tagged
  so the demo can show that machine translation happened and from where.
  """
  def machine_translate(nil, _from, _to), do: nil
  def machine_translate("", _from, _to), do: ""

  def machine_translate(text, from, to) when is_binary(text) do
    "[#{to}←#{from}] " <> apply_glossary(text, to)
  end

  # A tiny glossary so a few common words visibly change — enough to read as a
  # translation in the demo without a real MT vendor.
  @glossary %{
    "de" => %{
      "loan" => "Darlehen",
      "lender" => "Kreditgeber",
      "borrower" => "Kreditnehmer",
      "repayment" => "Rückzahlung"
    },
    "es" => %{
      "loan" => "préstamo",
      "lender" => "prestamista",
      "borrower" => "prestatario",
      "repayment" => "reembolso"
    },
    "fr" => %{
      "loan" => "prêt",
      "lender" => "prêteur",
      "borrower" => "emprunteur",
      "repayment" => "remboursement"
    },
    "nl" => %{
      "loan" => "lening",
      "lender" => "geldschieter",
      "borrower" => "lener",
      "repayment" => "terugbetaling"
    }
  }

  defp apply_glossary(text, to) do
    glossary = Map.get(@glossary, to, %{})

    Enum.reduce(glossary, text, fn {en, tr}, acc ->
      Regex.replace(~r/\b#{Regex.escape(en)}\b/i, acc, tr)
    end)
  end

  @doc "Stable content hash for staleness detection when a source changes."
  def source_hash(text) when is_binary(text) do
    :crypto.hash(:sha256, text) |> Base.encode16(case: :lower)
  end

  def source_hash(_), do: nil

  # --- Translation requests -------------------------------------------

  def list_translation_requests do
    Repo.all(from r in TranslationRequest, order_by: [desc: r.inserted_at])
  end

  def list_pending_requests do
    Repo.all(from r in TranslationRequest, where: r.status in ["pending", "needs_review"])
  end

  @lc_schemas %{
    "loan" => Kiva.Lending.LoanLc,
    "faq_entry" => Kiva.Content.FaqEntryLc,
    "team_post" => Kiva.Teams.TeamPostLc,
    "encouragement_message" => Kiva.Messaging.EncouragementMessageLc
  }

  @doc "The same work list powers staff totals, pages and per-application review."
  def list_review_queue, do: review_page(1).entries
  def review_queue_count, do: Repo.aggregate(queue(:all), :count)

  def review_page(page, filter \\ :all) do
    slice = if filter == :all, do: &combined_slice/3
    result = Kiva.ReviewPage.fetch(queue(filter), page, slice)

    records =
      result.entries
      |> Enum.group_by(& &1.type, & &1.id)
      |> Enum.flat_map(fn {type, ids} ->
        schema = Map.fetch!(@lc_schemas, type)
        rows = Repo.all(from r in schema, where: r.id in ^ids)

        rows =
          if type == "loan",
            do:
              Repo.preload(rows,
                loan: [:translations, borrower: :translations, corrections: :assignee]
              ),
            else: rows

        Enum.map(rows, &{{type, &1.id}, &1})
      end)
      |> Map.new()

    entries =
      for key <- result.entries, row = records[{key.type, key.id}], row do
        loan = Map.get(row, :loan)
        corrections = if loan, do: Enum.filter(loan.corrections, &(&1.lc_id == row.id)), else: []

        %{
          entity_type: key.type,
          lc_id: row.id,
          locale: row.locale_code,
          status: row.translation_status,
          row: row,
          loan: loan,
          original: loan && LoanApplications.source_lc(loan),
          history: corrections,
          task: Enum.find(corrections, &is_nil(&1.closed_at)),
          snippet: Map.get(row, :title) || Map.get(row, :question) || Map.get(row, :body)
        }
      end

    %{result | entries: entries}
  end

  defp queue(:all), do: combined_queue(&Function.identity/1)

  defp queue(filter) do
    drafts = from l in Loan, where: l.status in ["draft", "changes_requested"], select: l.id

    rows =
      from r in LoanLc,
        where:
          r.translation_status in ["machine", "needs_review", "rejected"] and
            not r.is_source and r.loan_id not in subquery(drafts),
        select: %{id: r.id, updated_at: r.updated_at, type: "loan"}

    case filter do
      :loans ->
        rows

      {:loan, id} ->
        where(rows, [r], r.loan_id == ^id)

      {:mine, id} ->
        mine =
          from c in LoanCorrection,
            where: c.assignee_id == ^id and not is_nil(c.lc_id) and is_nil(c.closed_at),
            select: c.lc_id

        where(rows, [r], r.id in subquery(mine))
    end
    |> subquery()
  end

  # Limit each constituent before the union. No item beyond the requested
  # prefix of its own queue can occur in that prefix of the combined order.
  defp combined_slice(direction, skip, take) do
    bound = fn q ->
      q
      |> order_by([r], [{^direction, r.updated_at}, {^direction, r.id}])
      |> limit(^(skip + take))
      |> subquery()
    end

    combined_queue(bound)
    |> order_by([r], [{^direction, r.updated_at}, {^direction, r.id}, {^direction, r.type}])
    |> offset(^skip)
    |> limit(^take)
    |> Repo.all()
  end

  defp combined_queue(bound) do
    other = Map.delete(@lc_schemas, "loan")

    Enum.reduce(other, bound.(queue(:loans)), fn {type, schema}, acc ->
      q =
        from r in schema,
          where: r.translation_status in ["machine", "needs_review"],
          select: %{id: r.id, updated_at: r.updated_at, type: type(^type, :string)}

      next = Ecto.Queryable.to_query(bound.(q))
      union_all(acc, ^next)
    end)
    |> subquery()
  end

  def lock_review("loan", lc_id) do
    loan_id = from r in LoanLc, where: r.id == ^lc_id, select: r.loan_id
    Repo.one(from l in Loan, where: l.id in subquery(loan_id), select: l.id, lock: "FOR UPDATE")
  end

  def lock_review(type, lc_id) do
    if schema = @lc_schemas[type] do
      Repo.one(from r in schema, where: r.id == ^lc_id, select: r.id, lock: "FOR UPDATE")
    end
  end

  # Pre-revision rejections have no assignee. A reviewer can claim them with a reason.
  def check_rejection(id, version) do
    case Repo.get(LoanLc, id) do
      %LoanLc{translation_status: "rejected"} = row ->
        case LoanCorrection.current(id) do
          nil -> check_target(Repo.preload(row, loan: :translations), version)
          _ -> {:error, :translation_already_reviewed}
        end

      _ ->
        check_review("loan", id, version)
    end
  end

  def check_review(type, id, version) do
    case review_state(type, id) do
      :awaiting when type == "loan" ->
        row = Repo.get!(LoanLc, id) |> Repo.preload(loan: :translations)
        check_target(row, version)

      :awaiting ->
        :ok

      :decided ->
        {:error, :translation_already_reviewed}

      :missing ->
        {:error, :translation_not_found}

      :unknown_entity_type ->
        {:error, :unknown_entity_type}
    end
  end

  defp check_target(row, version) do
    src = LoanApplications.source_lc(row.loan)

    cond do
      row.version != version or row.is_source or is_nil(src) ->
        {:error, :stale_review}

      row.loan.status in ["draft", "changes_requested"] ->
        {:error, :stale_review}

      row.source_hash && not LoanApplications.current_translation?(row, src) ->
        {:error, :stale_review}

      true ->
        :ok
    end
  end

  def check_revision(id, version, actor) do
    with %LoanLc{translation_status: "rejected"} = row <- Repo.get(LoanLc, id),
         %LoanCorrection{assignee_id: owner} when owner == actor.id <- LoanCorrection.current(id) do
      check_target(Repo.preload(row, loan: :translations), version)
    else
      _ -> {:error, :not_assigned}
    end
  end

  @doc """
  Whether a language-content row is still waiting on a reviewer.

  `:awaiting` for machine output and rows flagged for review, `:decided` once a
  reviewer has approved or rejected it. Approving something twice is not a
  second approval, it is a reviewer acting on a stale queue.
  """
  def review_state(entity_type, lc_id) do
    case Map.get(@lc_schemas, entity_type) do
      nil ->
        :unknown_entity_type

      schema ->
        case Repo.get(schema, lc_id) do
          nil -> :missing
          %{translation_status: s} when s in ~w(machine needs_review) -> :awaiting
          _ -> :decided
        end
    end
  end

  @doc "Approve a machine/needs_review LC row (any tracked entity type)."
  def approve(entity_type, lc_id, reviewer_id \\ nil) do
    schema = Map.fetch!(@lc_schemas, entity_type)

    row = Repo.get!(schema, lc_id)

    approval =
      if entity_type == "loan" and is_nil(row.source_hash) do
        src = Repo.get_by!(LoanLc, loan_id: row.loan_id, is_source: true)

        [
          translated_from_lc_id: src.id,
          source_locale_code: src.locale_code,
          source_hash: LoanApplications.fingerprint(src)
        ]
      else
        []
      end

    row =
      row |> Ecto.Changeset.change([translation_status: "approved"] ++ approval) |> Repo.update!()

    update_request(row, "completed")
    record_review_provenance(entity_type, row, "translation.approved", reviewer_id)
    row
  end

  def reject(entity_type, lc_id, reviewer_id, reason) do
    schema = Map.fetch!(@lc_schemas, entity_type)
    row = Repo.get!(schema, lc_id)

    if entity_type == "loan" do
      loan = Repo.get!(Loan, row.loan_id) |> Repo.preload(:translations)
      LoanCorrection.record(loan, reviewer_id, reviewer_id, reason, row)
    end

    row = row |> Ecto.Changeset.change(translation_status: "rejected") |> Repo.update!()
    update_request(row, "needs_review")
    record_review_provenance(entity_type, row, "translation.rejected", reviewer_id)
    row
  end

  def revise(id, editor, params) do
    row = Repo.get!(LoanLc, id) |> Repo.preload(loan: :translations)
    src = LoanApplications.source_lc(row.loan)
    fields = LoanApplications.text_fields()
    changeset = Ecto.Changeset.cast(row, params, fields)

    changeset =
      if LoanApplications.placeholder?(src.risk_summary_public),
        do: Ecto.Changeset.delete_change(changeset, :risk_summary_public),
        else: changeset

    values = Ecto.Changeset.apply_changes(changeset)

    complete =
      Enum.all?(fields, fn field ->
        present?(Map.fetch!(src, field)) == present?(Map.fetch!(values, field))
      end)

    if changeset.valid? and complete and map_size(changeset.changes) > 0 do
      updated =
        changeset
        |> Ecto.Changeset.change(
          translation_status: "needs_review",
          version: row.version + 1,
          translated_from_lc_id: src.id,
          source_locale_code: src.locale_code,
          source_hash: LoanApplications.fingerprint(src)
        )
        |> Repo.update!()

      from(l in Loan,
        where: l.id == ^row.loan_id and l.status in ["submitted_to_staff", "staff_review"]
      )
      |> Repo.update_all(inc: [review_round: 1])

      LoanCorrection.close(row.loan_id, row.id)
      update_request(updated, "needs_review")
      record_review_provenance("loan", updated, "translation.reviewed", editor.id)
      {:ok, updated}
    else
      {:error, :invalid_revision}
    end
  end

  defp present?(s), do: is_binary(s) and String.trim(s) != ""

  defp update_request(%LoanLc{} = row, status) do
    from(t in TranslationRequest,
      where:
        t.entity_type == "loan" and t.entity_id == ^row.loan_id and
          t.target_locale_code == ^row.locale_code
    )
    |> Repo.update_all(set: [status: status, updated_at: DateTime.utc_now(:second)])
  end

  defp update_request(_, _), do: :ok

  # Provenance is loan-scoped: only loan LC reviews land on a listing's trail.
  # Best-effort by design — a provenance failure never fails the review command.
  defp record_review_provenance("loan", row, event_type, reviewer_id) do
    reviewer = reviewer_id && Kiva.Accounts.get_user(reviewer_id)

    Kiva.Provenance.record_side_effect(%{
      loan_id: row.loan_id,
      subject_type: "translation",
      subject_ref: "loans_lc:#{row.id}",
      event_type: event_type,
      occurred_at: DateTime.utc_now() |> DateTime.truncate(:second),
      actor_kind: "human",
      actor_name: (reviewer && (reviewer.display_name || reviewer.email)) || "Staff reviewer",
      actor_role: (reviewer && reviewer.role) || "staff",
      actor_user_id: reviewer_id,
      source_locale: row.source_locale_code,
      target_locale: row.locale_code,
      # Review events derive FROM the reviewed translation content (matches the
      # fabricated grammar), so the chain links back to the produced event.
      source_hash: Kiva.Provenance.sha(row.borrower_story || row.title),
      visibility: "admin",
      details: %{translation_status: row.translation_status}
    })
  end

  defp record_review_provenance(_entity_type, _row, _event_type, _reviewer_id), do: :ok

  @doc "Upsert a translation request for an entity/target pair."
  def upsert_request(attrs) do
    %TranslationRequest{}
    |> TranslationRequest.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace, [:status, :source_locale_code, :updated_at]},
      conflict_target: [:entity_type, :entity_id, :target_locale_code],
      returning: true
    )
  end
end
