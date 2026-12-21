---
title: "Event, saga, command, aggregate. Repeat."
date: 2026-11-17 00:00:00 +0100
categories: [Microservices]
tags: [saga, events, commands, ddd, messaging, distributed-systems, thoughts]
mermaid: true
ref: evento-saga-comando-aggregato-ripeti
---

# Event, saga, command, aggregate. Repeat.

No incident this time. No offline database, no tripled bill, nobody woken up at night. Just a rule I came to understand over time. ☕

And I didn't get it from a book or from code: I got it **from monitoring**. A lifetime ago, once the monitoring was ready and the messages could finally be seen flowing, I noticed they always made the same loop. The names changed, not the shape. From there I dove in headfirst, until it became a mantra. 📈

## The rule

Here it is, in full:

> An **event** happens → the **saga** reacts and sends a **command** → a **handler** receives it and acts on the **aggregate** → the aggregate generates an **event** → and it starts over.
{: .prompt-tip }

```mermaid
flowchart TD
    E["📣 Event<br/>something happened"] --> S["🧭 Saga<br/>now what?"]
    S --> C["✉️ Command<br/>do this thing"]
    C --> H["🔧 Handler<br/>load, call, save"]
    H --> A["🧱 Aggregate<br/>can it be done?"]
    A --> E
```

That's it. I could end the post here, but it's worth looking at the pieces one at a time, because each does **one thing only**:

| Piece | Its question | What it must not do |
|---|---|---|
| **Event** | what happened? | ask anything of anyone |
| **Saga** | and now, what's next? | contain business rules |
| **Command** | what do I want to happen? | take for granted that it will |
| **Handler** | who do I need to wake up? | decide |
| **Aggregate** | can it be done? | know what comes next |

The distinction that matters most is the one between event and command, and you can already see it in the name:

- the **event** is a fact, in the past tense: `OrderReceived`. Many can listen to it, or none, and it can't be refused: it has already happened;
- the **command** is an intention, in the imperative: `PreparePizza`. It has a single recipient, who can also say no.

## The example: a pizza delivered to your door

A customer orders a margherita. 🍕 There are three services, each with its own aggregate: the customer's **wallet**, the **kitchen** and the **delivery**.

| Event | The saga sends | Aggregate | New event |
|---|---|---|---|
| `OrderReceived` | `ChargePayment` | Wallet | `PaymentCharged` |
| `PaymentCharged` | `PreparePizza` | Kitchen | `PizzaReady` |
| `PizzaReady` | `DeliverPizza` | Delivery | `PizzaDelivered` |
| `PizzaDelivered` | nothing, it's done ✅ | | |

Read it line by line: it's always the same loop.

### One loop, in code

I use Rebus syntax, but only to have something concrete. The snippets are stripped to the bone.

**The saga** listens to events and sends commands. It doesn't know how much credit the customer has or how to bake a pizza: it only knows what comes next.

```csharp
public class OrderSaga(IBus bus) : Saga<OrderSagaData>,
    IAmInitiatedBy<OrderReceived>,
    IHandleMessages<PaymentCharged>,
    IHandleMessages<PizzaReady>,
    IHandleMessages<PizzaDelivered>
{
    public async Task Handle(OrderReceived e)
    {
        Data.OrderId = e.OrderId;
        await bus.Send(new ChargePayment(e.OrderId, e.CustomerId, e.Amount));
    }

    public Task Handle(PaymentCharged e) => bus.Send(new PreparePizza(e.OrderId));

    public Task Handle(PizzaReady e) => bus.Send(new DeliverPizza(e.OrderId));

    public Task Handle(PizzaDelivered e)
    {
        MarkAsComplete();
        return Task.CompletedTask;
    }

    // CorrelateMessages: each event finds its saga through OrderId
}
```

**The handler** is a courier: it loads the aggregate, hands it the request, saves and publishes what happened.

```csharp
public class ChargePaymentHandler(IWallets wallets, IBus bus)
    : IHandleMessages<ChargePayment>
{
    public async Task Handle(ChargePayment cmd)
    {
        var wallet = await wallets.Get(cmd.CustomerId);

        wallet.Charge(cmd.OrderId, cmd.Amount);

        await wallets.Save(wallet);
        foreach (var evt in wallet.NewEvents)
            await bus.Publish(evt);
    }
}
```

**The aggregate** is the only one that decides. And whatever it decides, it tells it with an event.

```csharp
public void Charge(Guid orderId, decimal amount)
{
    if (_chargedOrders.Contains(orderId)) return;   // already done: the message is a duplicate

    if (amount > _credit)
    {
        NewEvents.Add(new PaymentRejected(orderId));
        return;
    }

    _credit -= amount;
    _chargedOrders.Add(orderId);
    NewEvents.Add(new PaymentCharged(orderId));
}
```

### And if it goes wrong?

The part I like the most: **even the error follows the same rule**. Not enough credit? It's not an exception climbing up the chain, it's a fact: `PaymentRejected`. The saga receives it and decides what's next.

The courier gets a flat tire on an already-paid pizza? Same loop, in reverse:

```mermaid
flowchart LR
    A["DeliveryFailed"] --> B["Saga"]
    B --> C["RefundPayment"]
    C --> D["Wallet"]
    D --> E["PaymentRefunded"]
```

That's what books call **compensation**. No special mechanism is needed: it's another event, another command, another aggregate.

## Everything changes, except the rule

### Orchestrated or choreographed

This is usually where the holy wars start. The difference, at bottom, is **where whoever reacts lives**:

- **orchestrated**: there's a central saga, like the one above. It listens to all the events and sends all the commands. The flow is read in one place;
- **choreographed**: there's no orchestrator. Each service listens to the events it cares about and reacts on its own. The kitchen hears `PaymentCharged` and gives itself the `PreparePizza` command.

In choreography the command often doesn't travel on a queue, because it stays inside the service, and sometimes it's just a method call. But the step is there all the same: an event arrives, someone decides what to do with it, an aggregate acts, another event comes out.

### Brokers, languages and frameworks

Same story with the tools. Only the vocabulary changes:

| | Command (one recipient) | Event (whoever wants listens) |
|---|---|---|
| **Azure Service Bus** | queue | topic with subscriptions |
| **RabbitMQ** | exchange to a queue | exchange to many queues |
| **Rebus** | `bus.Send` | `bus.Publish` |
| **NServiceBus** | `context.Send` | `context.Publish` |

.NET or Java, the question to ask is identical: *is this message a fact or a request? And who decides what happens next?*

## How you notice you're breaking it

If you know the loop, the places where it breaks jump out. 🔍 These are the signs to look for:

- ⚠️ **An event that gives orders.** `SendEmailEvent` is a command in disguise. If whoever publishes it expects someone to do something, it's not an event.
- ⚠️ **A saga that knows too much.** If there's an `if (credit > amount)` inside, that rule belongs to the aggregate.
- ⚠️ **A handler that does two jobs.** Does it call an endpoint *and then* write to the database? I've already written about how that ends: [the database was offline, the ASNs weren't](/en/posts/the-database-was-offline/). 🙃
- ⚠️ **An aggregate that knows the next step.** If the wallet sends `PreparePizza`, you've just taught a wallet to run a kitchen.
- ⚠️ **A step that ends in silence.** No event, neither good nor bad: the saga just sits there waiting forever.

## Flow first, then code

Today this rule is the foundation of every architecture of mine, and it has changed the order in which I look at things: **always the flow first, then how the code is written**.

Before opening a class, I want to be able to write the pizza table: which event, which command, which aggregate, which new event. If the table adds up, the code can always be fixed. If it doesn't, the cleanest code in the world will do the wrong thing beautifully.

## What the rule doesn't do

If all the messages go through here, in my experience everything else gets a lot easier. But it's not magic, and a couple of things remain on you:

- **duplicates**: a message can arrive twice. That's why the aggregate checks whether the order has already been charged;
- **saving and publishing together**: if the process dies between `Save` and `Publish`, the event is lost and the loop stops. The classic answer is the *outbox*: you save the event in the same transaction as the data, and publish it right after;
- **time**: if an event never arrives, someone has to notice. A timeout in the saga is, guess what, another message to react to.

> And it's not needed everywhere. If your flow is a form that saves a row, a database transaction works great. The rule is for when the steps live in different services.
{: .prompt-info }

## TL;DR

> **Event → saga → command → handler → aggregate → event.** The event tells, the saga picks the next step, the command asks, the handler carries, the aggregate decides. Orchestrated or choreographed, RabbitMQ or Azure Service Bus, .NET or Java, Rebus or NServiceBus: the names change, the loop is the same. Flow first, then code. And when a flow doesn't add up, try fitting it into this line: the piece that doesn't fit is almost always the first place to look. 🍕
{: .prompt-tip }
