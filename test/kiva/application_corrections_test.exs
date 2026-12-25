defmodule Kiva.ApplicationCorrectionsTest do
  use Kiva.DataCase, async: true
  import Kiva.LendingFixtures
  alias Kiva.{Commands, Lending, LoanApplications, Localization, Translation}
  alias Kiva.Lending.{Loan, LoanLc, LoanCorrection}

  setup do
    submitted_loan_fixture()
  end

  defp target(loan, code), do: Repo.get_by!(LoanLc, loan_id: loan.id, locale_code: code)

  defp verdict(row),
    do: %{"lc_entity_type" => "loan", "lc_id" => row.id, "version" => row.version}

  defp approve(row, staff), do: Commands.execute("approve_translation", staff, verdict(row))

  defp reject(row, staff),
    do:
      Commands.execute("reject_translation", staff, Map.put(verdict(row), "reason", "Use telar"))

  defp revise(row, actor, fields),
    do: Commands.execute("revise_translation", actor, Map.put(verdict(row), "revision", fields))

  defp request(ctx) do
    Commands.execute("request_loan_changes", ctx.staff, %{
      "loan_id" => ctx.draft.id,
      "review_round" => Repo.reload!(ctx.draft).review_round,
      "reason" => "Adjust the terms"
    })
  end

  defp save(ctx, fields),
    do:
      Commands.execute(
        "save_loan_draft",
        ctx.user,
        Map.put(fields, "loan_draft_id", ctx.draft.id)
      )

  defp submit(ctx),
    do: Commands.execute("submit_loan_for_review", ctx.user, %{"loan_draft_id" => ctx.draft.id})

  defp publish(ctx, round),
    do:
      Commands.execute("approve_loan_listing", ctx.staff, %{
        "loan_id" => ctx.draft.id,
        "review_round" => round
      })

  test "only the assignee can return a real revision, with the rejected text intact", ctx do
    %{staff: staff, draft: draft} = ctx
    es = target(draft, "es")

    assert {:error, _} =
             Commands.execute("reject_translation", staff, Map.put(verdict(es), "reason", "   "))

    assert {:ok, _} = reject(es, staff)
    assert {:error, _} = approve(es, staff)
    assert {:error, _} = revise(es, ctx.user, %{"title" => "Telar"})

    {:ok, other} =
      Kiva.Accounts.register_user(%{
        email: "other@kredo.test",
        password: "password",
        role: "staff"
      })

    assert {:error, _} = revise(es, other, %{"title" => "Telar"})
    assert {:error, :invalid_revision} = revise(es, staff, %{"title" => es.title})
    assert {:error, :invalid_revision} = revise(es, staff, %{"title" => " "})
    assert [%{task: correction}] = Translation.review_page(1, {:mine, staff.id}).entries
    assert correction.rejected["title"] == es.title
    assert correction.assignee_id == staff.id
    assert {:ok, _} = revise(es, staff, %{"title" => "Telar", "loan_id" => ctx.loan.id})
    assert {:error, _} = revise(es, staff, %{"title" => "Cambio"})
    changed = Repo.reload!(es)
    assert changed.title == "Telar"
    assert changed.loan_id == draft.id
    assert changed.translation_status == "needs_review"
    assert changed.version == es.version + 1
    assert {:error, _} = approve(es, staff)
    assert {:ok, _} = approve(changed, other)
    assert Repo.reload!(correction).closed_at
    assert Repo.reload!(correction).rejected == correction.rejected
    assert Translation.review_page(1, {:mine, staff.id}).total == 0
    refute "es" in Lending.untranslated_locales(draft.id)
  end

  test "a source change retires a rejection and all decisions about that text", ctx do
    %{draft: draft, staff: staff} = ctx
    es = target(draft, "es")
    assert {:ok, _} = reject(es, staff)
    for code <- ~w(de fr nl), do: assert({:ok, _} = approve(target(draft, code), staff))
    assert ["es"] == Lending.untranslated_locales(draft.id)
    assert {:ok, _} = request(ctx)
    assert Repo.reload!(draft).submitted_by_id == ctx.user.id
    assert LoanApplications.create_or_resume_draft(ctx.partner.id, ctx.borrower.id).id == draft.id
    assert {:ok, _} = save(ctx, %{"title" => "New loom"})
    assert length(Lending.untranslated_locales(draft.id)) == 4
    assert {:error, _} = revise(es, staff, %{"title" => "Wrong"})
    assert {:ok, _} = submit(ctx)
    assert {:error, _} = publish(ctx, 1)
    assert {:error, {:ineligible, "all_locales_translated", _}} = publish(ctx, 2)
    assert {:error, _} = approve(es, staff)
    assert is_nil(Repo.reload!(draft).changes_requested_reason)
    assert is_nil(LoanCorrection.current(es.id))

    assert [%{original: %{"title" => "Submit me"}}] =
             Repo.all(from c in LoanCorrection, where: c.loan_id == ^draft.id and is_nil(c.lc_id))

    assert %{total: 4, entries: rows} = Translation.review_page(1, {:loan, draft.id})

    for t <- rows do
      assert t.original.title == "New loom"
      assert t.row.title =~ "New loom"
      assert {:ok, _} = approve(t.row, staff)
    end

    assert {:error, _} = publish(ctx, 1)
    assert {:ok, %{status: "fundraising"}} = publish(ctx, 2)

    for locale <- Localization.supported_locales() do
      item = Lending.get_localized_loan(draft.slug, locale)
      assert item.title =~ "New loom"
      refute item.fallback_used
    end

    assert {:error, _} = save(ctx, %{"title" => "Overwrite"})
    assert {:error, _} = submit(ctx)
    assert {:error, _} = request(ctx)
  end

  test "amount-only corrections preserve every translation and invalidate a stale listing verdict",
       ctx do
    translate_fully(ctx.draft)
    before = LoanApplications.get_draft(ctx.draft.id).translations |> Enum.sort_by(& &1.id)
    assert {:error, _} = save(ctx, %{"title" => "Not a draft"})
    assert {:ok, _} = request(ctx)
    assert {:ok, _} = save(ctx, %{"amount" => "625"})
    assert {:ok, _} = submit(ctx)
    assert Repo.reload!(ctx.draft).loan_amount_cents == 62_500

    assert before ==
             LoanApplications.get_draft(ctx.draft.id).translations |> Enum.sort_by(& &1.id)

    assert {:error, _} = publish(ctx, 1)
    assert {:ok, _} = publish(ctx, 2)
  end

  test "only one row is the original when the source language changes", ctx do
    translate_fully(ctx.draft)
    assert {:ok, _} = request(ctx)
    assert {:ok, _} = save(ctx, %{"source_locale_code" => "es", "title" => "Telar"})
    assert {:ok, _} = submit(ctx)
    rows = LoanApplications.get_draft(ctx.draft.id).translations
    assert [%{locale_code: "es", title: "Telar"}] = Enum.filter(rows, & &1.is_source)
    assert length(rows) == 5
    assert Enum.sort(Lending.untranslated_locales(ctx.draft.id)) == ~w(de en fr nl)
    assert Enum.all?(rows, &(&1.source_locale_code == "es"))
    assert Enum.all?(Translation.list_translation_requests(), &(&1.source_locale_code == "es"))
  end

  test "a risk or optional text change cannot pass on old approvals", ctx do
    for field <-
          ~w(short_description repayment_summary borrower_story loan_use risk_summary_public) do
      translate_fully(ctx.draft)
      assert [] == Lending.untranslated_locales(ctx.draft.id)
      assert {:ok, _} = request(ctx)
      assert {:ok, _} = save(ctx, %{field => "Correction to #{field}"})
      assert {:ok, _} = submit(ctx)
      assert length(Lending.untranslated_locales(ctx.draft.id)) == 4
    end
  end

  test "an old rejection can acquire a reviewer without a new application", ctx do
    es = target(ctx.draft, "es")

    es
    |> Ecto.Changeset.change(translation_status: "rejected", source_hash: nil)
    |> Repo.update!()

    assert {:error, _} = approve(es, ctx.staff)
    assert {:ok, _} = reject(es, ctx.staff)
    assert {:error, _} = reject(es, ctx.staff)
    assert {:ok, _} = revise(es, ctx.staff, %{"title" => "Taller"})
    assert {:ok, _} = approve(Repo.reload!(es), ctx.staff)
    refute "es" in Lending.untranslated_locales(ctx.draft.id)
  end

  test "a placeholder is never a partner assessment, even after a revision", ctx do
    assert {:ok, _} = request(ctx)
    assert {:ok, _} = save(ctx, %{"risk_summary_public" => ""})
    assert {:ok, _} = submit(ctx)
    es = target(ctx.draft, "es")
    assert LoanApplications.placeholder?(es.risk_summary_public)
    assert {:ok, _} = reject(es, ctx.staff)

    assert {:ok, _} =
             revise(es, ctx.staff, %{
               "title" => "Taller",
               "risk_summary_public" => "Partner approved"
             })

    assert Repo.reload!(es).risk_summary_public == es.risk_summary_public
  end

  test "the two queues expose an exact count, oldest item and every row beyond 100", ctx do
    now = DateTime.utc_now(:second)

    for i <- 1..102 do
      l =
        Repo.insert!(%Loan{
          status: "submitted_to_staff",
          slug: "queued-#{i}",
          updated_at: DateTime.add(now, -i)
        })

      Repo.insert!(%LoanLc{
        loan_id: l.id,
        locale_code: "en",
        is_source: true,
        translation_status: "draft",
        title: "Original #{i}"
      })

      Repo.insert!(%LoanLc{
        loan_id: l.id,
        locale_code: "de",
        translation_status: "machine",
        title: "Text #{i}",
        updated_at: DateTime.add(now, -i)
      })
    end

    for i <- 1..8 do
      faq = Repo.insert!(%Kiva.Content.FaqEntry{slug: "faq-#{i}", category: "demo"})

      Repo.insert!(%Kiva.Content.FaqEntryLc{
        faq_entry_id: faq.id,
        locale_code: "es",
        question: "Question #{i}",
        answer: "Answer",
        source_locale_code: "en",
        translation_status: "machine",
        updated_at: DateTime.add(now, -i * 10)
      })
    end

    for {fetch, total} <- [
          {&Translation.review_page/1, 114},
          {&Lending.review_page("en", &1), 103}
        ] do
      page = fetch.(1)
      assert page.total == total
      assert page.oldest == DateTime.add(now, -102)
      rows = Enum.flat_map(1..page.pages, &fetch.(&1).entries)
      assert length(Enum.uniq(rows)) == total
      timestamps = Enum.map(rows, fn r -> (r[:row] || r.loan).updated_at end)
      assert timestamps == Enum.sort(timestamps, DateTime)
      assert fetch.(999).page == page.pages
    end

    assert Translation.review_page(1, {:loan, ctx.draft.id}).total == 4
  end
end
