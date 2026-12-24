# Recurring payments

**Folio** · Morrow Studio · Payment schedules

Schedule **$2,400** for Northline Studio on January 8. Confirming the schedule adds it to the calendar. No funds move today.

```mermaid
flowchart LR
    A[Choose repeat] --> B[Confirm]
    B --> C[Scheduled]
    C --> D[Due date]
    D --> E[Transfer]
    E -->|Next date| C
```

## Repeat dates

Count from the first payment, not the previous transfer. If a month has no matching day, use its last day.

```ts
function dueDay(
  day: number,
  year: number,
  month: number,
) {
  const end = new Date(
    Date.UTC(year, month, 0),
  );
  const last = end.getUTCDate();
  return Math.min(day, last);
}
```

| First payment | Repeat | Next two dates |
| --- | --- | --- |
| Jan 8, 2029 | Every month | Feb 8, Mar 8 |
| Jan 8, 2029 | Every 3 months | Apr 8, Jul 8 |
| Jan 31, 2029 | Every month | Feb 28, Mar 31 |

## Review in Folio

1. Open **Schedule** and choose the repeat interval.
2. Check the first payment date and the account ending in 4619.
3. Select **Confirm schedule**. Payments shows three transfers in January, totaling **$4,980**.
