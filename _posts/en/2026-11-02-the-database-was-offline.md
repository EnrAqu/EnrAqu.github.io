---
title: "The database was offline, the ASNs weren't"
date: 2026-11-02 00:00:00 +0100
categories: [Microservices]
tags: [idempotency, messaging, retry, dotnet, distributed-systems, azure-from-the-field]
mermaid: true
ref: il-database-era-offline-gli-asn-no
---

# The database was offline, the ASNs weren't

Retry is one of those things you add to sleep better. The database isn't answering? Relax, the message will retry by itself. ☕

Then you find out that on every attempt **everything that came before the database** was retried too. Including the call that created an inbound shipment in somebody else's system.

Today there's no fresh-off-the-press incident: we're going with a **flashback**. 📼 This time I have no numbers, queries or charts to show you, but only because the case dates back a few years. Every now and then it feels right to look back too, without evidence in hand. You'll forgive me just this once.

## The problem

*Fade out, little jingle, a few years ago.*

On paper the flow was trivial. A message arrived and a handler did two things:

1. called an external endpoint that **created an ASN**;
2. wrote the response, with the ASN number, **to our database**.

> ASN stands for *Advance Shipping Notice*: it's the notice that tells the warehouse "this goods is coming, in these quantities". When the goods arrive, they're received against that ASN.
{: .prompt-info }

I no longer have the original code in front of me, but reconstructed from memory and simplified, the gist was this:

```csharp
public class CreateAsnHandler(IAsnApi asnApi, IAsnRepository repository)
{
    public async Task Handle(CreateAsn command, CancellationToken ct)
    {
        // 1. external effect: from here on the ASN exists
        var response = await asnApi.CreateAsync(command, ct);

        // 2. internal effect: if the db is offline, exception 💥
        await repository.SaveAsync(command.ShipmentId, response.AsnNumber, ct);
    }
}
```

Then the database went offline. The endpoint, on the other hand, was doing great, and so:

- the call succeeded and the ASN was created;
- the write to the database failed and the message went into error;
- the message was retried, **from the beginning**;
- after 5 attempts there were **5 ASNs for the same shipment**.

But there was only one load of goods. Repeat that for the messages that went through at that moment and you get lots of ASNs created, many of them **never received**. Stock says hi. 🙃

## The analysis

### Retry doesn't resume, it restarts

A message's retry doesn't know which line you had reached. It redelivers the message and the handler starts over from the top, with all its effects.

```mermaid
sequenceDiagram
    participant Q as Queue
    participant H as Handler
    participant E as ASN endpoint
    participant D as Database
    loop 5 attempts
        Q->>H: CreateAsn
        H->>E: create ASN
        E-->>H: ok, new ASN
        H->>D: save the response
        D--xH: offline
        H-->>Q: error, retry
    end
    Note over E: 5 ASNs created
    Note over D: 0 ASNs saved
```

The worst part is the last line: the ASNs exist, but **we know nothing about them**. The only place where we would have written their number was the one that wasn't answering.

And if the database comes back halfway through, the result is sneakier. This table doesn't come from the logs of back then, it's just the handler's logic lined up:

| When the database comes back | ASNs created | ASNs saved by us | Orphan ASNs |
|---|---|---|---|
| right away, on the 1st attempt | 1 | 1 | 0 ✅ |
| on the 3rd attempt | 3 | 1 | 2 |
| after the 5th attempt | 5 | 0 | 5 |

In the middle case the message **ends well**. No final error and one ASN number saved correctly. It's just that over there, there are two more. 🔍

### It wasn't the database's fault

The temptation is to say "the database was down, oh well". But databases go offline: maintenance, failovers, network. Retry exists precisely for that.

The flaw was ours: we had put **two effects with different rules inside the same retry unit**.

| | Endpoint call | Database write |
|---|---|---|
| Where it acts | external system | on our side |
| Can a transaction undo it? | no | yes |
| Is repeating it harmless? | **no**, it creates another ASN | yes, if you write it properly |

No transaction covers both: rolling back the database doesn't delete an ASN created in another system. And if the operation isn't **idempotent**, that is, if doing it twice isn't the same as doing it once, every retry is a new effect in the real world.

> Before putting a retry on a handler, look at **everything** inside it, not just the line that can fail. The right question is: "if it starts over after this line, what happens twice?"
{: .prompt-tip }

## The solution

End of the flashback, back to the present. What follows isn't the chronicle of the fix back then: it's **how I'd set it up today**, starting from the root mistake, those two steps in the same handler.

### Step 1: two handlers, two retries

The first handler calls the endpoint and publishes a message with the response. The second takes that message and writes to the database.

```csharp
// Handler 1: creates the ASN, doesn't know a database exists
public class CreateAsnHandler(IAsnApi asnApi, IMessageBus bus)
{
    public async Task Handle(CreateAsn command, CancellationToken ct)
    {
        var response = await asnApi.CreateAsync(command, ct);

        await bus.PublishAsync(
            new AsnCreated(command.ShipmentId, response.AsnNumber), ct);
    }
}

// Handler 2: saves the ASN, doesn't know an endpoint exists
public class SaveAsnHandler(IAsnRepository repository)
{
    public Task Handle(AsnCreated message, CancellationToken ct) =>
        repository.SaveIfMissingAsync(message.ShipmentId, message.AsnNumber, ct);
}
```

```mermaid
flowchart LR
    A["CreateAsn"] --> B["Handler 1:<br/>calls the endpoint"]
    B --> C["AsnCreated<br/>(with the ASN number)"]
    C --> D["Handler 2:<br/>writes to the db"]
    D -->|"db offline"| C
    D -->|"ok"| E["Saved ✅"]
```

With the database offline, now **only the write** is repeated. And if the second handler's attempts run out too, the message left in the dead letter already contains the ASN number: when the database comes back, you put it back in the queue and you're done, without creating anything new.

### Step 2: the second handler must withstand duplicates

An *at-least-once* queue can deliver the same message more than once, so the write has to be repeatable too. A constraint on the key does most of the work:

```sql
CREATE TABLE dbo.ShipmentAsn (
    ShipmentId  varchar(50) NOT NULL PRIMARY KEY,  -- one shipment, one ASN
    AsnNumber   varchar(50) NOT NULL
);

INSERT INTO dbo.ShipmentAsn (ShipmentId, AsnNumber)
SELECT @ShipmentId, @AsnNumber
WHERE NOT EXISTS (
    SELECT 1 FROM dbo.ShipmentAsn WHERE ShipmentId = @ShipmentId
);
```

If two deliveries arrive together, one of the two can still run into the primary key. That's fine: the constraint is there on purpose, and on the next round the `NOT EXISTS` finds the row.

> If the row is already there but with a **different** `AsnNumber`, don't silently ignore it: it means a duplicate ASN was born somewhere. That's the right moment for a warning log, not for a shrug.
{: .prompt-warning }

### Step 3: closing the remaining hole

Splitting the handlers **doesn't make ASN creation idempotent**. It narrows the window in which things can go wrong, but the window is still there:

- the endpoint creates the ASN, but the response gets lost in a **timeout**;
- the endpoint answers, but the process dies **before publishing** `AsnCreated`.

In both cases the first handler starts over and creates a second ASN. To close the hole, whoever is on the other side must be able to recognize the request too. In order of preference:

1. **Idempotency key.** If the endpoint supports it, you send it a key that stays the same on every attempt, and it returns the ASN already created.
2. **Unique external reference.** If the ASN has a field for your reference and the system rejects duplicates, the second attempt fails in a recognizable way.
3. **Look before you create.** Ask whether an ASN already exists for that shipment, and create it only if it's missing. It works, but between the lookup and the creation two parallel attempts can still sneak in.

For the first option, the detail that matters is where the key comes from:

```csharp
// ❌ new key on every attempt: protects against nothing
request.Headers.Add("Idempotency-Key", Guid.NewGuid().ToString());

// ✅ key tied to the operation: the same on every retry
request.Headers.Add("Idempotency-Key", $"create-asn-{command.ShipmentId}");
```

> `Idempotency-Key` isn't magic: if the endpoint doesn't handle it, it's just a header like any other and gets ignored. Don't take it for granted that it's supported: check the documentation and try sending the same request twice in a test environment.
{: .prompt-warning }

### And what about the queue's duplicate detection?

Not here. On Azure Service Bus, for example, *duplicate detection* discards messages **sent** twice with the same `MessageId`. In a case like this the message is just one, **redelivered** several times because the handler fails. For the queue, everything is perfectly regular.

## The effects

Again, no measurements: these are the consequences of the design, with their pros and cons.

- ✅ An offline database **no longer creates ASNs**: the write is repeated, not the call.
- ✅ The ASN number **isn't lost**: it travels in the message, even when the message ends up in the dead letter.
- ✅ Each handler can have **its own retry policy**: many attempts with growing waits for the database, much more caution for the endpoint.
- ⚠️ The window between call and publish **remains**, until the endpoint recognizes duplicates. The two handlers alone reduce the problem, they don't eliminate it.
- ⚠️ There's a moment in which the ASN exists and our database **doesn't know yet**. Whoever reads that table has to take that into account.
- ⚠️ The second handler's dead letter **has to be watched**: every message in there is a real ASN that doesn't show up on our side.
- ⚠️ The fix only applies from the deploy onwards. The duplicate ASNs already created don't disappear: they have to be reconciled and closed in the system that generated them.

## TL;DR

> If a handler calls an endpoint **and then** writes to the database, retry repeats both: with the database offline, 5 attempts make 5 ASNs. Split the two effects into two handlers linked by a message that carries the response, so only what failed gets repeated. Make the write repeatable with a uniqueness constraint, and protect creation with an idempotency key that doesn't change between attempts. Retry is a great friend, but it has a short memory: it always starts over from the top. 📦
{: .prompt-tip }

If you're curious about what happens when queues fill up too fast instead, there's the post on [backpressure in Santa's factory](/en/posts/christmas-backpressure/). 🎅
