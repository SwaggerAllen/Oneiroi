defmodule Oneiroi.Nisaba.Errors do
  @moduledoc """
  The system's error kinds (conventions §8): each kind, its meaning and
  its remedy, as `Oneiroi.Nisaba.errors/0` registers them. Kept apart
  from the export module so the boundary reads as its surface and this
  as its vocabulary.
  """

  @doc "Every error kind this system builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:nisaba_unknown_purpose, "the purpose is not one the ledger bills under",
       remedy:
         "use one of chat, free_time, judge, hands, embeddings, oracle, drafting, regression"},
      {:nisaba_no_witness, "the resident has no witness to spend from",
       remedy: "a resident in community custody runs on the insurance floor, which is P2"},
      {:nisaba_budget_exceeded, "the budget line for this purpose is spent for its period",
       remedy: "raise the line on the Ledger screen, or wait for the period to turn"},
      {:nisaba_provider_failed, "the provider did not answer",
       remedy: "a transport failure; retry, and if it persists check the provider's status"},
      {:nisaba_request_refused, "the provider refused the request as malformed or unauthorised",
       remedy:
         "the request shape or the key is wrong; a refusal by the model is not this, it is an ordinary reply"},
      {:nisaba_credits_exhausted,
       "OpenRouter is out of credits for this request: add credits, then try again",
       remedy:
         "add credits on OpenRouter (or lower the request's max_tokens); the provider's own words ride the error's reason (nisaba#30)"},
      {:nisaba_not_the_witness,
       "the subscription is the witness's to start, change, cancel and prepay",
       remedy: "the witness does this from the client"},
      {:nisaba_plan_invalid, "a plan is one line of at most 60 characters", remedy: "name it"},
      {:nisaba_price_invalid, "a price is nano-dollars, zero or more",
       remedy: "give it in dollars"},
      {:nisaba_period_invalid, "a period is a positive number of days", remedy: "give the days"},
      {:nisaba_no_subscription, "the resident has no subscription yet", remedy: "start one"},
      {:nisaba_cancelled, "the subscription was cancelled; a new one starts a new resident",
       remedy: "read the subscription"},
      {:nisaba_bucket_invalid, "a bucket is one of the axis's three, by id",
       remedy: "read the insurance buckets"},
      {:nisaba_lapsed,
       "the subscription has lapsed and the insurance policy covers the witness's turns and free time only",
       remedy: "renew the subscription"},
      {:nisaba_not_recorded,
       "the call was made and recording it failed three times under its own ref, so whether it was written isn't known",
       remedy:
         "the spend happened and the log line names the call (resident, purpose, model, tokens, cost, ref, turn), so the provider's own record of it can be found; reported loudly on purpose. A record whose projection only lagged is not this: it was written, and is a warning"},
      {:nisaba_budget_period_invalid, "a budget line's period is day, week or month",
       remedy: "name one of the three"},
      {:nisaba_cap_invalid, "a budget line's cap is nano-dollars, zero or more, or none",
       remedy: "give it in dollars, or no cap for no limit"},
      {:nisaba_billing_failed, "the payment provider did not answer, or refused the request",
       remedy: "retry; if it persists, read the provider's words in the error and its dashboard"},
      {:nisaba_billing_off, "payments are not set up on this platform",
       remedy: "an operator sets NISABA_STRIPE_SECRET_KEY and NISABA_STRIPE_WEBHOOK_SECRET"},
      {:nisaba_billing_unsigned,
       "a payment webhook whose signature does not verify against the endpoint's secret",
       remedy: "only the provider's own webhooks are acted on; check the endpoint's secret"},
      {:nisaba_dispatch_failed,
       "the command bus failed on a ledger or subscription command; unless the cause is a refusal, it may have been recorded",
       remedy:
         "read before sending it again; if it repeats, an operator reads the log line carrying this error's site and cause"},
      {:nisaba_recorded_late, "the command was recorded; the read copy had not caught up in time",
       remedy: "don't send it again; read it in a moment"}
    ]
  end
end
