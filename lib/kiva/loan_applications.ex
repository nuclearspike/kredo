defmodule Kiva.LoanApplications do
  @moduledoc """
  Partner-facing loan application flow: create/resume a draft loan, capture and
  reuse borrower facts, and submit for staff review. Mutations are invoked
  through `Kiva.Commands` (the single mutation path); this module is the domain
  logic those command handlers call.
  """
  import Ecto.Query, warn: false
  alias Kiva.Repo
  alias Kiva.Lending.{Loan, LoanLc, LoanCorrection}
  alias Kiva.Borrowers.Borrower
  alias Kiva.{Localization, Translation, Audit}

  @lc_fields ~w(title short_description borrower_story loan_use repayment_summary risk_summary_public)a

  def list_partner_borrowers(partner_id, cursor \\ nil, limit \\ 24) do
    from(b in Borrower,
      where: b.partner_id == ^partner_id,
      order_by: [desc: b.inserted_at, desc: b.id],
      limit: ^(limit + 1),
      preload: [:translations, sector: :translations, activity: :translations]
    )
    |> partner_borrower_keyset(Kiva.Pagination.decode(cursor))
    |> Repo.all()
  end

  defp partner_borrower_keyset(q, nil), do: q

  defp partner_borrower_keyset(q, {ts, id}),
    do: where(q, [b], b.inserted_at < ^ts or (b.inserted_at == ^ts and b.id < ^id))

  def get_draft(id) do
    Repo.get(Loan, id)
    |> Repo.preload([:translations, borrower: :translations])
  end

  def list_partner_drafts(partner_id) do
    Repo.all(
      from l in Loan,
        where:
          l.partner_id == ^partner_id and
            l.status in ["draft", "submitted_to_staff", "staff_review", "changes_requested"],
        order_by: [
          desc: l.status == "changes_requested",
          desc: l.status != "draft",
          desc: l.updated_at,
          desc: l.id
        ],
        preload: [:translations, :submitted_by, borrower: :translations]
    )
  end

  @doc "Create a fresh draft for a partner (optionally pre-seeded from a borrower), or resume an open one."
  def create_or_resume_draft(partner_id, borrower_id) do
    base =
      from l in Loan,
        where: l.partner_id == ^partner_id and l.status in ["draft", "changes_requested"],
        order_by: [desc: l.status == "changes_requested", desc: l.updated_at, desc: l.id],
        limit: 1

    query =
      if borrower_id,
        do: where(base, [l], l.borrower_id == ^borrower_id),
        else: where(base, [l], is_nil(l.borrower_id))

    case Repo.one(query) do
      %Loan{} = draft ->
        draft

      nil ->
        borrower = borrower_id && Repo.get(Borrower, borrower_id)

        {:ok, draft} =
          %Loan{}
          |> Loan.changeset(%{
            slug: "draft-#{System.unique_integer([:positive])}",
            status: "draft",
            partner_id: partner_id,
            borrower_id: borrower_id,
            sector_id: borrower && borrower.sector_id,
            activity_id: borrower && borrower.activity_id,
            country_code: borrower && borrower.country_code,
            trust_model: "partner_facilitated",
            source_locale_code: "en",
            loan_amount_cents: 0,
            currency_code: "USD"
          })
          |> Repo.insert()

        draft
    end
  end

  @doc """
  Reuse suggestions for a repeat loan: the borrower's sector/activity/country and
  business summary, plus their most recent loan's terms.
  """
  def reuse_suggestions(%Borrower{} = borrower) do
    borrower =
      Repo.preload(borrower, [:translations, sector: :translations, activity: :translations])

    source_lc =
      Enum.find(borrower.translations, & &1.is_source) || List.first(borrower.translations)

    last_loan =
      Repo.one(
        from l in Loan,
          where:
            l.borrower_id == ^borrower.id and
              l.status not in ~w(draft submitted_to_staff changes_requested staff_review),
          order_by: [desc: l.inserted_at],
          limit: 1
      )

    %{
      sector_id: borrower.sector_id,
      activity_id: borrower.activity_id,
      country_code: borrower.country_code,
      business_summary: source_lc && source_lc.business_summary,
      display_name: source_lc && source_lc.display_name,
      prior_amount_cents: last_loan && last_loan.loan_amount_cents,
      prior_term_months: last_loan && last_loan.repayment_term_months
    }
  end

  def reuse_suggestions(_), do: %{}

  @doc "Update a draft's canonical fields and its source language-content row."
  def update_draft(draft_id, params, actor) do
    draft = get_draft(draft_id)

    if editable?(draft, actor) do
      with {:ok, saved} <- draft |> draft_changes(params) |> Repo.update() do
        save_source(saved, params)
        {:ok, saved}
      end
    else
      {:error, :draft_unavailable}
    end
  end

  @doc "Apply a single reuse suggestion to a canonical field."
  def apply_suggestion(draft_id, field_key, value)
      when field_key in ~w(sector_id activity_id country_code trust_model) do
    draft = Repo.get!(Loan, draft_id)
    {:ok, _} = draft |> Loan.changeset(%{field_key => value}) |> Repo.update()
    :ok
  end

  def apply_suggestion(_draft_id, _field_key, _value), do: :ok

  def text_fields, do: @lc_fields

  def editable?(%Loan{partner_id: pid, status: status, submitted_by_id: owner}, %{
        id: id,
        managed_partner_id: pid
      })
      when not is_nil(pid),
      do: status == "draft" or (status == "changes_requested" and owner in [nil, id])

  def editable?(_, _), do: false

  @doc "Validate the same fields for the partner checklist and the command gate."
  def missing_fields(draft) do
    src = source_lc(draft)

    fields = [
      borrower_id: draft.borrower_id != nil,
      sector_id: draft.sector_id != nil,
      amount: Kiva.Money.valid_lend_amount?(draft.loan_amount_cents),
      term: is_integer(draft.repayment_term_months) and draft.repayment_term_months > 0,
      title: present?(src && src.title),
      borrower_story: present?(src && src.borrower_story),
      loan_use: present?(src && src.loan_use)
    ]

    for {key, false} <- fields, do: key
  end

  def draft_complete?(draft_id) do
    case get_draft(draft_id) do
      nil -> false
      draft -> missing_fields(draft) == []
    end
  end

  def has_source_content?(draft_id) do
    case get_draft(draft_id) do
      nil -> false
      draft -> present?((source_lc(draft) || %{title: nil}).title)
    end
  end

  @doc """
  Submit a complete draft for staff review: status -> submitted_to_staff, create
  translation requests for the non-source locales, and record an audit event.
  """
  def submit_for_review(draft_id, actor \\ nil) do
    draft = get_draft(draft_id)
    ensure_risk_summary(draft)

    loan =
      draft
      |> Ecto.Changeset.change(
        status: "submitted_to_staff",
        review_round: draft.review_round + 1,
        submitted_by_id: actor && actor.id,
        changes_requested_reason: nil
      )
      |> Repo.update!()
      |> Repo.preload(:translations, force: true)

    LoanCorrection.close(loan.id, :source)
    src_row = source_lc(loan)

    story_hash = src_row && Kiva.Provenance.sha(src_row.borrower_story || src_row.title)
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    if src_row do
      Kiva.Provenance.record_side_effect(%{
        loan_id: loan.id,
        subject_type: "story",
        subject_ref: "loans_lc:#{src_row.id}",
        event_type: "story.authored",
        occurred_at: now,
        actor_kind: "human",
        actor_name: (actor && (actor.display_name || actor.email)) || "Partner staff",
        actor_role: (actor && actor.role) || "partner",
        actor_user_id: actor && actor.id,
        source_locale: loan.source_locale_code,
        content_hash: story_hash,
        visibility: "admin",
        details: %{original_language: loan.source_locale_code}
      })
    end

    Kiva.Provenance.record_side_effect(%{
      loan_id: loan.id,
      subject_type: "listing",
      subject_ref: "loan:#{loan.id}",
      event_type: "listing.submitted",
      occurred_at: now,
      actor_kind: "human",
      actor_name: (actor && (actor.display_name || actor.email)) || "Partner staff",
      actor_role: (actor && actor.role) || "partner",
      actor_user_id: actor && actor.id,
      source_locale: loan.source_locale_code,
      source_hash: story_hash,
      visibility: "admin",
      details: %{}
    })

    generate_machine_translations(loan, src_row)
    Kiva.Notifications.application_update(loan, "application_submitted")

    Audit.record(%{
      event_type: "loan.submitted_for_review",
      target_type: "loan",
      target_id: to_string(loan.id),
      summary: "Partner submitted loan ##{loan.id} for review"
    })

    loan
  end

  @placeholder "Demo placeholder. The partner has not provided a risk assessment."
  @old_placeholder "Reviewed by the field partner; standard repayment terms apply."

  def placeholder?("[" <> _ = text) do
    case String.split(text, "] ", parts: 2) do
      [_, value] -> value in [@placeholder, @old_placeholder]
      _ -> false
    end
  end

  def placeholder?(text) when is_binary(text),
    do: String.trim(text) in ["", @placeholder, @old_placeholder]

  def placeholder?(text), do: is_nil(text)

  defp ensure_risk_summary(loan) do
    src = source_lc(loan)

    if src && placeholder?(src.risk_summary_public) && src.risk_summary_public != @placeholder do
      save_source(loan, %{"risk_summary_public" => @placeholder})
    end
  end

  @doc "A review covers the source language and every translated field, including optional text."
  def fingerprint(src) do
    [src.locale_code | Enum.map(@lc_fields, &Map.fetch!(src, &1))]
    |> :erlang.term_to_binary()
    |> Translation.source_hash()
  end

  def current_translation?(row, src) do
    src != nil and not row.is_source and row.translated_from_lc_id == src.id and
      row.source_locale_code == src.locale_code and row.source_hash == fingerprint(src)
  end

  defp generate_machine_translations(loan, src) do
    from = src.locale_code

    for target <- Localization.supported_locales(), target != from do
      previous = Enum.find(loan.translations, &(&1.locale_code == target))

      unless previous && current_translation?(previous, src) &&
               previous.translation_status in ~w(machine needs_review approved published rejected) do
        attrs =
          Map.new(@lc_fields, fn k ->
            {k, Translation.machine_translate(Map.fetch!(src, k), from, target)}
          end)

        row =
          write_text(
            previous,
            Map.merge(attrs, %{
              loan_id: loan.id,
              locale_code: target,
              is_source: false,
              source_locale_code: from,
              translated_from_lc_id: src.id,
              source_hash: fingerprint(src),
              translation_status: "machine"
            })
          )

        if previous, do: LoanCorrection.close(loan.id, previous.id)

        {:ok, _} =
          Translation.upsert_request(%{
            entity_type: "loan",
            entity_id: loan.id,
            source_locale_code: from,
            target_locale_code: target,
            status: "pending"
          })

        Kiva.Provenance.record_side_effect(%{
          loan_id: loan.id,
          subject_type: "translation",
          subject_ref: "loans_lc:#{row.id}",
          event_type: "translation.machine",
          occurred_at: DateTime.utc_now() |> DateTime.truncate(:second),
          actor_kind: "ai",
          actor_name: "mock-mt",
          actor_role: "machine translator",
          tool: %{provider: "kredo-ai", model: "mock-mt-v0"},
          source_locale: from,
          target_locale: target,
          source_hash: Kiva.Provenance.sha(src.borrower_story || src.title),
          content_hash: Kiva.Provenance.sha(row.borrower_story || row.title),
          visibility: "admin",
          details: %{translation_status: "machine"}
        })
      end
    end
  end

  def source_lc(%Loan{translations: trs, source_locale_code: src}) when is_list(trs) do
    Enum.find(trs, &(&1.locale_code == src and &1.is_source))
  end

  def source_lc(_), do: nil

  # Keep one current row per language. A decision must name its version.
  # The private correction snapshot retains both texts before any replacement.
  defp write_text(nil, attrs), do: %LoanLc{} |> LoanLc.changeset(attrs) |> Repo.insert!()

  defp write_text(row, attrs) do
    row |> LoanLc.changeset(Map.put(attrs, :version, row.version + 1)) |> Repo.update!()
  end

  defp save_source(draft, params) do
    src = Enum.find(draft.translations, & &1.is_source)
    current = Enum.find(draft.translations, &(&1.locale_code == draft.source_locale_code))

    fields =
      Map.new(@lc_fields, fn key ->
        value = Map.get(params, to_string(key), src && Map.fetch!(src, key))

        value =
          if key == :risk_summary_public and !present?(value) and not is_nil(src) and
               src.risk_summary_public == @placeholder, do: @placeholder, else: value

        {key, if(present?(value), do: String.trim(value))}
      end)

    if is_nil(src) or src.locale_code != draft.source_locale_code or
         Map.take(src, @lc_fields) != fields do
      from(r in LoanLc,
        where: r.loan_id == ^draft.id and r.locale_code != ^draft.source_locale_code
      )
      |> Repo.update_all(set: [translation_status: "stale", is_source: false])

      LoanCorrection.close(draft.id, :translations)

      if src && src.locale_code != draft.source_locale_code do
        from(t in Kiva.Localization.TranslationRequest,
          where:
            t.entity_type == "loan" and t.entity_id == ^draft.id and
              t.target_locale_code == ^draft.source_locale_code
        )
        |> Repo.delete_all()
      end

      write_text(
        current,
        Map.merge(fields, %{
          loan_id: draft.id,
          locale_code: draft.source_locale_code,
          source_locale_code: draft.source_locale_code,
          is_source: true,
          translation_status: "draft",
          translated_from_lc_id: nil,
          source_hash: nil
        })
      )
    end
  end

  defp present?(s) when is_binary(s), do: String.trim(s) != ""
  defp present?(_), do: false

  defp draft_changes(draft, params) do
    attrs =
      Map.take(
        params,
        ~w(loan_amount_cents repayment_term_months sector_id activity_id country_code trust_model source_locale_code borrower_id)
      )

    attrs =
      if Map.has_key?(params, "amount"),
        do: Map.put(attrs, "loan_amount_cents", cents(params["amount"])),
        else: attrs

    attrs =
      if Map.has_key?(params, "term"),
        do: Map.put(attrs, "repayment_term_months", params["term"]),
        else: attrs

    draft
    |> Loan.changeset(attrs)
    |> Ecto.Changeset.validate_number(:repayment_term_months,
      greater_than: 0,
      less_than: 2_147_483_648
    )
    |> Ecto.Changeset.validate_required([:source_locale_code])
    |> Ecto.Changeset.validate_inclusion(:source_locale_code, Localization.supported_locales())
    |> Ecto.Changeset.foreign_key_constraint(:sector_id)
    |> Ecto.Changeset.foreign_key_constraint(:borrower_id)
  end

  defp cents(""), do: 0

  defp cents(amount) when is_binary(amount) do
    case Regex.run(~r/^(\d{1,12})(?:\.0{1,2})?$/, String.trim(amount)) do
      [_, n] -> String.to_integer(n) * 100
      _ -> :invalid
    end
  end

  defp cents(_), do: :invalid
end
