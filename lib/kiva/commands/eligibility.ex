defmodule Kiva.Commands.Eligibility do
  @moduledoc """
  Named eligibility checks referenced by command specs. Each returns `:ok` or
  `{:error, reason}`.

  An unrecognised name is refused rather than allowed. A gate is only as good as
  the spelling of its name, and a check that silently passes reads exactly like
  a check that ran: `approve_loan_listing` shipped for months naming a gate that
  no clause matched. `eligibility_checks_test.exs` fails the build if a command
  names a check with no implementation, so this clause should be unreachable.
  """
  import Ecto.Query, only: [from: 2]

  alias Kiva.Borrowers.Borrower
  alias Kiva.Lending.Loan
  alias Kiva.LoanApplications
  alias Kiva.Partners.Partner
  alias Kiva.Repo
  alias Kiva.Teams.Team
  alias Kiva.Trust.Trustee

  @spec check(String.t(), term(), map()) :: :ok | {:error, term()}

  # The acting partner must own the draft loan they are editing/submitting.
  def check("partner_owns_draft", %{managed_partner_id: pid} = actor, params)
      when not is_nil(pid) do
    case Repo.get(Loan, draft_id(params)) do
      %Loan{partner_id: ^pid} = draft ->
        cond do
          !LoanApplications.editable?(draft, actor) ->
            {:error, :draft_unavailable}

          params["review_round"] && revision_number(params["review_round"]) != draft.review_round ->
            {:error, :stale_review}

          params["borrower_id"] && draft.borrower_id &&
              int(params["borrower_id"]) != draft.borrower_id ->
            {:error, :not_owner}

          true ->
            :ok
        end

      nil ->
        {:error, :draft_not_found}

      _ ->
        {:error, :not_owner}
    end
  end

  def check("partner_owns_draft", _actor, _params), do: {:error, :not_a_partner}

  def check("draft_complete", _actor, params) do
    if LoanApplications.draft_complete?(draft_id(params)),
      do: :ok,
      else: {:error, :draft_incomplete}
  end

  def check("required_lc_source_exists", _actor, params) do
    if LoanApplications.has_source_content?(draft_id(params)),
      do: :ok,
      else: {:error, :missing_source_content}
  end

  def check("partner_review_complete", _actor, params) do
    case Repo.get(Loan, loan_id(params)) do
      %Loan{status: s, review_round: round} when s in ["submitted_to_staff", "staff_review"] ->
        if revision_number(Map.get(params, "review_round", 1)) == round,
          do: :ok,
          else: {:error, :stale_review}

      nil ->
        {:error, :loan_not_found}

      _ ->
        {:error, :not_submitted_for_review}
    end
  end

  def check("risk_summary_present", _actor, params) do
    loan = Repo.get(Loan, loan_id(params)) |> maybe_preload()
    src = loan && Enum.find(loan.translations, & &1.is_source)

    if src && is_binary(src.risk_summary_public) && String.trim(src.risk_summary_public) != "",
      do: :ok,
      else: {:error, :missing_risk_summary}
  end

  # A listing goes live in every supported language or not at all: publishing
  # one that only reads in some of them puts a borrower's story in front of
  # lenders who cannot read it. The error names the locales still outstanding
  # so the reviewer knows what to clear.
  def check("all_locales_translated", _actor, params) do
    case Kiva.Lending.untranslated_locales(loan_id(params)) do
      [] -> :ok
      {:error, reason} -> {:error, reason}
      pending -> {:error, {:translations_pending, pending}}
    end
  end

  # New lending (basket adds and lends) only flows into fundraising loans.
  def check("loan_fundraising", _actor, params) do
    case Repo.get(Loan, loan_id(params)) do
      nil -> {:error, :loan_not_found}
      %Loan{} = loan -> if Loan.lendable?(loan), do: :ok, else: {:error, :loan_not_fundraising}
    end
  end

  def check("lend_amount_valid", _actor, params) do
    Loan.check_amount(Repo.get(Loan, loan_id(params)), Kiva.Money.lend_amount(params))
  end

  # --- target exists ---------------------------------------------------
  #
  # Several handlers reach straight for `Repo.get!` or match on `{:ok, _}`.
  # Without these, a stale id from a queue somebody else already worked is a
  # crash rather than an answer.

  def check("loan_exists", _actor, params) do
    if Repo.exists?(from l in Loan, where: l.id == ^loan_id(params)),
      do: :ok,
      else: {:error, :loan_not_found}
  end

  def check("team_exists", _actor, params) do
    if Repo.exists?(from t in Team, where: t.id == ^int(params["team_id"])),
      do: :ok,
      else: {:error, :team_not_found}
  end

  def check("partner_exists", _actor, params) do
    if Repo.exists?(from p in Partner, where: p.id == ^int(params["partner_id"])),
      do: :ok,
      else: {:error, :partner_not_found}
  end

  def check("trustee_exists", _actor, params) do
    if Repo.exists?(from t in Trustee, where: t.id == ^int(params["trustee_id"])),
      do: :ok,
      else: {:error, :trustee_not_found}
  end

  # --- values the domain actually accepts ------------------------------

  def check("locale_supported", _actor, params) do
    if Kiva.Localization.supported?(params["locale_code"] || params[:locale_code]),
      do: :ok,
      else: {:error, :unsupported_locale}
  end

  # An organization is either trading or it is suspended. Anything else is a
  # typo on its way into a status column that used to accept it.
  def check("org_status_valid", _actor, params) do
    if params["status"] in ~w(active suspended),
      do: :ok,
      else: {:error, {:invalid_status, params["status"]}}
  end

  def check("team_visibility_valid", _actor, params) do
    visibility = params["visibility"] || params[:visibility] || "public"

    if visibility in ~w(public private invite_only),
      do: :ok,
      else: {:error, {:invalid_visibility, visibility}}
  end

  # --- the target is in a state where the action means something -------

  def check("notification_page_valid", _actor, params) do
    ids = params["ids"] || params[:ids]

    if is_list(ids) and length(ids) in 1..30 and Enum.all?(ids, &(is_integer(&1) and &1 > 0)),
      do: :ok,
      else: {:error, :invalid_page}
  end

  def check("partner_receipts", actor, params) do
    with :ok <- current_payment_actor(actor), do: Kiva.Commands.RepaymentBatch.check(params)
  end

  def check("loan_has_repayment_due", actor, params) do
    with :ok <- current_payment_actor(actor),
         %Loan{} = loan <- payment_loan(params) do
      loan
      |> Repo.preload(repayment_schedule: :items)
      |> Kiva.Lending.check_repayment(actor, params["installment_id"] || params[:installment_id])
    else
      nil -> {:error, :loan_not_found}
      error -> error
    end
  end

  # A field partner may release the funds before the crowd reaches the goal.
  def check("loan_awaiting_disbursal", actor, params) do
    case payment_loan(params) do
      nil ->
        {:error, :loan_not_found}

      %Loan{disbursed_at: nil} = loan ->
        if Kiva.Lending.can_disburse?(actor, loan),
          do: :ok,
          else: {:error, :disbursal_unavailable}

      %Loan{} ->
        {:error, :already_disbursed}
    end
  end

  def check("translation_awaiting_review", _actor, params) do
    Kiva.Translation.check_review(
      params["lc_entity_type"],
      int(params["lc_id"]),
      revision_number(Map.get(params, "version", 1))
    )
  end

  def check("assigned_translation", actor, params) do
    if is_map(params["revision"]) do
      Kiva.Translation.check_revision(
        int(params["lc_id"]),
        revision_number(params["version"]),
        actor
      )
    else
      {:error, :invalid_revision}
    end
  end

  def check("translation_rejectable", actor, %{"lc_entity_type" => "loan"} = params) do
    with :ok <- check("reason_present", actor, params) do
      Kiva.Translation.check_rejection(
        int(params["lc_id"]),
        revision_number(Map.get(params, "version", 1))
      )
    end
  end

  def check("translation_rejectable", actor, params),
    do: check("translation_awaiting_review", actor, params)

  def check("reason_present", _actor, params) do
    if is_binary(params["reason"]) and String.trim(params["reason"]) != "",
      do: :ok,
      else: {:error, :missing_reason}
  end

  def check("message_awaiting_moderation", _actor, params) do
    case Kiva.Messaging.moderation_state(int(params["message_id"])) do
      :held -> :ok
      :decided -> {:error, :message_already_moderated}
      :missing -> {:error, :message_not_found}
    end
  end

  # Revoking a permission the user only inherits from their role deletes
  # nothing, and reports success for work that did not happen.
  def check("direct_grant_exists", _actor, params) do
    if Kiva.Permissions.direct_grant?(int(params["user_id"]), params["permission_key"]),
      do: :ok,
      else: {:error, :no_direct_grant}
  end

  # --- the actor stands in the right relationship to the target --------

  def check("actor_manages_partner", %{managed_partner_id: pid}, _params) when not is_nil(pid),
    do: :ok

  def check("actor_manages_partner", _actor, _params), do: {:error, :not_a_partner}

  def check("partner_owns_borrower", %{managed_partner_id: pid}, params)
      when not is_nil(pid) do
    case int(params["borrower_id"] || params[:borrower_id]) do
      # Starting an application without naming a borrower yet is legitimate.
      nil ->
        :ok

      bid ->
        case Repo.get(Borrower, bid) do
          %Borrower{partner_id: ^pid} -> :ok
          nil -> {:error, :borrower_not_found}
          _ -> {:error, :not_owner}
        end
    end
  end

  def check("partner_owns_borrower", _actor, _params), do: {:error, :not_a_partner}

  def check(name, _actor, _params), do: {:error, {:unknown_eligibility_check, name}}

  # A workspace can outlive the partner assignment it opened with.
  defp current_payment_actor(%{role: role}) when role in ~w(staff admin), do: :ok

  defp current_payment_actor(%Kiva.Accounts.User{
         role: "partner",
         id: id,
         managed_partner_id: pid
       })
       when is_integer(id) and is_integer(pid) do
    if Repo.exists?(
         from u in Kiva.Accounts.User,
           where: u.id == ^id and u.role == "partner" and u.managed_partner_id == ^pid
       ), do: :ok, else: {:error, :wrong_partner}
  end

  defp current_payment_actor(_), do: {:error, :wrong_partner}

  defp payment_loan(params) do
    case Ecto.Type.cast(:id, loan_id(params)) do
      {:ok, id} when is_integer(id) and id > 0 and id <= 9_223_372_036_854_775_807 ->
        Repo.get(Loan, id)

      _ ->
        nil
    end
  end

  defp revision_number(value) do
    case Ecto.Type.cast(:integer, value) do
      {:ok, n} when is_integer(n) -> n
      _ -> nil
    end
  end

  defp int(nil), do: nil
  defp int(v) when is_integer(v), do: v

  defp int(v) when is_binary(v) do
    case Integer.parse(v) do
      {i, _} -> i
      :error -> nil
    end
  end

  defp draft_id(params), do: params["loan_draft_id"] || params[:loan_draft_id]
  defp loan_id(params), do: params["loan_id"] || params[:loan_id] || draft_id(params)
  defp maybe_preload(nil), do: nil
  defp maybe_preload(loan), do: Repo.preload(loan, :translations)
end
