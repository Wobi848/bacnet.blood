# Schedules and calendars

Part of the [README](../README.md). A Schedule object (type 17) has a week of times and values, exceptions to it, and the
value it has now; a Calendar object (type 6) is a list of dates that exceptions can name. They are read here, typed, and
the value of a schedule at a moment is worked out by a function that sends nothing. **Writing a schedule or a calendar is not
there yet**: nothing in the library changes either of them (it is on the [roadmap](roadmap.md)).

```rust
fn read_a_schedule(mut client: bacnet.Client, device: bacnet.Device, schedule: bacnet.ObjectId) -> Vec<str> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let reading = client.read_schedule(device, schedule)?
    let lines: Vec<str> = []
    for day in 0..reading.schedule.weekly.len() {
        lines.push(std.text.join([change.show() for change in reading.schedule.weekly[day].clone()], ", "))
    }
    for problem in reading.problems { lines.push(problem.show()) }
    lines
}
```

`Client.read_schedule` gives a `ScheduleReading`: the `Schedule` and the `problems`. A `Schedule` has the `effective_period`,
the `weekly` days (seven, Monday first, each a list of `TimeValue`), the `exceptions` (`SpecialEvent`: a period, its changes
and its priority), the `default_value`, the properties it `controls`, the `priority_for_writing`, the `present_value`, the
`reliability` and `out_of_service`. A property that the device does not have is `.None` or empty. One that it refuses, or
whose value cannot be read, is a `Problem` (with the index of the element when it is one), and everything else is read on:
a day that cannot be read is empty, an exception that cannot be read is left out. `schedule.complete` is false then, or
when the effective period, the week or the exceptions could not be read whole, and `value_at` decides nothing for such a
schedule. `Client.read_calendar` does the same for a Calendar: `dates` (`CalendarEntry`) and `present_value`.

Dates keep their wildcards. A `CalendarDate` has the four fields of a BACnet date, each possibly `UNSPECIFIED`; the
months 13 and 14 (odd, even) and the days 32, 33 and 34 (last, odd, even) are kept as the device wrote them, and `show`
gives `*-even-last`. A `CalendarEntry` is a date, a `Range` of dates or a `WeekAndDay`; an exception's period is such an
entry or the object of a Calendar (`ExceptionPeriod.Calendar`).

A week that does not have seven days, or a day that is answered with no values, is a problem and the schedule is not complete.
A device that cannot send the exceptions, the week, the date list or the references whole (it aborts, or says the answer is
too large) is not given up: an array (the week, the exceptions) is read by index, the length first, and a list (the
dates, the references) by position with ReadRange, 16 elements at a time and fewer when that is still too much. Not more than
`MAX_SCHEDULE_ELEMENTS` (256) elements are read piece by piece; a longer one is read as far as that and is a problem, so
that the schedule or calendar is not complete. A device that does not answer, cannot be reached, or has no such object
fails the whole call, as `Client.read` does; an object of another type fails with `Error.OutOfRange` and nothing is
sent. A ReadRange answer whose count of items does not fit the items it holds is not trusted: it is a problem and the list is
read no further. `client.read_local_time(device)` gives the clock the schedules of the device go by (Local_Date and Local_Time);
the date is read again after the time and all is read again, three times at most, when it changed in between (at midnight).

## The value at a moment

```rust
fn value_now(mut client: bacnet.Client, device: bacnet.Device, schedule: bacnet.ObjectId, calendar: bacnet.ObjectId) -> str needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let found = client.read_schedule(device, schedule)?.schedule
    let holidays = client.read_calendar(device, calendar)?.calendar
    let now = client.read_local_time(device)?
    found.value_at([holidays], now).show()
}
```

`schedule.value_at(calendars, moment)` is a pure function: no network, no clock. The moment is a `DateTime` of the
device's local time with every field but the weekday given (the weekday is worked out from the date); the calendars are
those the caller has read for the exceptions that name one. The answer is one of

- `ScheduleNow.Value { value, source }`, the source being `Default`, `Weekly { weekday }` or `Exception { index, priority }`;
- `ScheduleNow.NotActive`: the date is outside the effective period (see below);
- `ScheduleNow.Unclear(why)`.

The rules are those of clause 12.24 of ASHRAE 135, as explained in the interpretations IC 135-2008-2, IC 135-2010-1 and
IC 135-2010-8 and in addendum 135-2020bv; they are put here in our own words:

- The **current value of a list** of changes (the changes of a day of the week, or of an exception) is its latest change at
  or before the moment; a change counts from its own time on, to the hundredth of a second. When no change has come yet, or the
  latest one is a change to `Null`, the list has **no** current value.
- Inside the effective period (its first and last day are in it; a bound that is all wildcards means no bound) all exceptions
  that apply to the day are tried by priority, 1 first, and those of one priority by their place in the list, the lower first.
  **The first with a current value decides.** One without (nothing yet, or `Null`) is passed over to the next exception, then
  the day of the week, then the default value.
- An exception applies on the dates of its entry or, when it names a Calendar, on any date of that calendar. A date entry
  matches field by field with its wildcards (month 13 odd, 14 even; day 32 the last day of the month, 33 odd, 34 even). A week
  of the month is 1 for the days 1 to 7, 2 for 8 to 14 and so on to 5; **6 is the last seven days of the month**, whatever its
  length (22 to 28 of 28 days, 25 to 31 of 31).
- The day of the week works the same way: its current value, else the default value. A day never takes over the value of
  the day before. A default value of `Null` is a value, `Value.Null`.
- **Outside the effective period** the schedule is not active. By IC 135-2010-8 it then does not work out its value and its
  Present_Value stays what it was; so `value_at` gives `NotActive` and not a value, and the reader says so in words.

What it does **not** decide, and says so with `Unclear` instead of guessing; there is no test that says otherwise:

- a schedule that was not read whole, or a moment that is not one existing date and time (a wildcard, February 30, 24:00);
- a date range of which one bound is only partly a wildcard (also for the effective period);
- a change time with a wildcard in a list that is looked at, and two changes of that list at the same latest time;
- an exception that could matter but cannot be told: its calendar was not given or not read whole, or its date entry has a
  code unknown here, among them the codes 7 to 9 of the week of the month. It matters only when no exception that ranks before
  it has already decided, so the same exception is harmless behind one that decides (the tests try both orders);
- nothing has a current value and the schedule has no default value.

The cases of the tests are written out by hand (the week boundary from Sunday to Monday, the second at which a change
counts, the first and last day of a period, leap years, the months of 28 to 31 days, the wildcards above).

## The reader

```sh
bacnet_reader schedule ADDRESS schedule,1 [--at "2026-11-02 06:00"] [--bind IP] [--port N]
bacnet_reader schedule ADDRESS calendar,1
```

The first shows the effective period, the default, what it controls, the week day by day, the exceptions by number and the
value, at `--at` (the device's date and time) or at the device's own clock; the calendars that the exceptions name are
read for that. The second lists the dates of a Calendar. Problems, and calendars that cannot be read (with the reason), are
lines on stderr. Outside the effective period the value line says "not active".
Neither writes anything.

## What was checked

In memory, with a device built octet by octet (`simulated/schedules_tests.blood`): all properties, a device that
sends too much for one answer, a day and an exception that cannot be read, no exceptions, silence, no such object, an
exception schedule of 100,000 exceptions and a date list that never ends, counts of items that lie, a week of six or eight days,
a day with no values, a clock that turns over midnight, and the frames changed (`schedule_mutation_tests.blood`).
Against the reference devices (`tests/schedules.sh`, [testing](testing.md)): bacnetio's plant (a week from Monday to
Friday) and the server of bacnet-stack (an empty week and a Calendar without dates) are read, the week and the number of
exceptions are compared with what bacnetio reads, and the value for the device's own clock with the Present_Value
the device reports. **No reference device has an exception or a calendar with dates**, so exceptions and calendar dates
were checked in memory only; never tried on real equipment.
