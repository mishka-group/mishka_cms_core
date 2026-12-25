# When a job runs twice

A job can run a second time. The core's are in the `workers/` folders of `runtime/`, `notify/` and `mail/`. This page says when, what must happen then, and how to make a
job that reaches another system safe. It is mishka_automation's page of the same matter, in words true of any job
(`mishka_automation/docs/when-a-step-runs-twice.md`).

## When a job runs again

- **A retry.** A job that fails, runs past its time limit, or ends uncertain is tried again. A failure that says another try
  would fail the same way is not worth one: an address inside this network or that is not a web address, or an HTTP answer such as
  404. A timeout, a 429 and a 5xx are.
- **A crash.** The server stops, or the job is killed, after it acted but before its answer was written down. The job runs again
  and reaches the same call.
- **A person sends it again.** That is new work with a new key, and it is meant to act again.

The first two are repeats of the same work. Give both the same **key**, made of what the work is and never of the try:
`<record>:<step>:<visit>`. An item of a list has its own part in the key, so two items never share one.

| The server stops | Then |
|---|---|
| before it reached the other system | the job runs, once |
| in the middle of its call | the call is made again with the same key; one that must not repeat is not, and ends as "nobody can say", for a person to look at |
| after its answer, before it was written down | the call must be answered by the receiver as the first one was |

To know that a call which must not repeat was made, write so on the row just before the call.

## What a repeat does

Say it for every job that changes something, where the job is defined:

| Word | What a repeat does | So |
|---|---|---|
| **harmless** | Nothing new: it changes nothing outside, and gives the same answer again. | Run it again. |
| **ours** | Nothing new: its effect is a row written once by its key, and delivered once. | Run it again; the second row with the same key is never written. |
| **keyed** | Nothing new, **if the receiver honours the key**: the job sends its key, and the receiver answers the second call with the first call's result. | Keep the answer, and try again on a failure. |
| **unsafe** | The effect may happen twice. | Try it once. A failure or an uncertain end is told to a person. |

A `GET` is harmless, any other method is keyed or unsafe. A message to a service that reads no key is unsafe.

**A time-out says nothing about what the receiver did.** Never delete or undo a row because of one: ask the other side what is
true, or leave it to a person.

## Does the receiver honour the key

Send the same request twice with the same key and look at what changed:

```sh
curl -X POST https://api.example.com/orders \
  -H "idempotency-key: check-1" -H "content-type: application/json" -d '{"sku": "A1"}'
curl -X POST https://api.example.com/orders \
  -H "idempotency-key: check-1" -H "content-type: application/json" -d '{"sku": "A1"}'
```

One order, and the same answer both times: it honours the key. Two orders: it ignores it. Stripe, PayPal and many payment and
mail services keep the key with its result.

## Three safe patterns

1. **Call it once.** The call is made once, also when the server stops in the middle of it. Setting the tries to 1 stops only
   the retries: a stop of the server still repeats the call, so the row written before it is what holds.
2. **Send the key**, the way the receiver expects it: a header or a field.
3. **Ask a person first**, and let a person look at one that went wrong before anything runs twice.

## Afterwards, look

A call answers "ok" when it returned. Where it matters, read back what is true afterwards: the row from the database, the
broadcast, the page that shows it. When the two disagree, what was read back is the one to believe. For writes an agent makes the core
does this (`agent:operations`, `guides/agent-receipts.md`).

## In a test

Run the same job twice and assert that nothing changed the second time. Kill it after its call and before its answer, and run
it again: `crash_after_step/2` of `mishka_automation/lib/mishka_automation/test/engine.ex` is one that does.
