# Example spec

One or two sentences that say what changes for the user. This paragraph shows larger than the rest.

> [!IMPORTANT]
> A decision that everything below depends on.

## Out of scope

- What this doesn't cover.

## How it works

EX-1 builds this part. A ticket in `data.json` becomes a link with its state.

```mermaid
flowchart LR
  A[Open] --> B{Signed in?}
  B -->|Yes| C[Home]
  B -->|No| D[Sign in]
```

### Data

```js
const example = { id: 'EX-1', state: 'working' };
```

## Done when

- [x] A finished line.
- [ ] A line still to do.

## Tickets

| Ticket | Change | Waits on |
| --- | --- | --- |
| EX-1 | First part | |
| EX-2 | Second part | EX-1 |

## Open questions

> [!WARNING]
> A question that blocks the work, and who answers it.
