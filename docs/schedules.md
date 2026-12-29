# Schedules and calendars

Part of the [README](../README.md). A Schedule object (type 17) has a week of times and values, exceptions to it, and the
value it has now; a Calendar object (type 6) is a list of dates that exceptions can name. They are read here, typed, and
the value of a schedule at a moment is worked out by a function that sends nothing. They are written too, with the same
types ([Writing](#writing)); nothing is written unless the caller calls `Client.write_schedule` or `Client.write_calendar`.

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

## Writing

```rust
fn change_monday_and_check(mut client: bacnet.Client, device: bacnet.Device, id: bacnet.ObjectId) -> str needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let schedule = client.read_schedule(device, id)?.schedule
    schedule.weekly[0] = [bacnet.TimeValue { time: bacnet.TimeOfDay { hour: 6, minute: 30, second: 0, hundredth: 0 }, value: bacnet.Value.Real(21.0) }]
    let report = client.write_schedule(device, schedule, .Day(1))?
    if !report.is_done() { return "not written whole" }
    std.text.join([change.show() for change in client.read_schedule(device, id)?.schedule.weekly[0].clone()], ", ")
}
```

What was read is changed and written back: `Client.write_schedule(device, schedule, part)` writes the `part` of `schedule`
(`SchedulePart`: `Week`, `Day(1..7)`, `Exceptions`, `Exception(n)` from 1, `EffectivePeriod`, `DefaultValue`), and
`Client.write_calendar(device, calendar)` the whole list of dates. Nothing is written that is not named. **Not written here:**
`List_Of_Object_Property_References` and `Priority_For_Writing`; no priority is sent (these properties are not commandable).
`Value.Constructed` is still not written (`Error.Unwritable`). AddListElement and RemoveListElement are not used.

**What is checked before anything is sent.** A wrong schedule is `Error.InvalidSchedule { fault, property, element, change }`
and nothing leaves; the error says the property, the element (a day from 1, an exception from 1, a date from 1) and the change
within it. The faults (`ScheduleFault`): a time with a wildcard (a change happens at one time), a time that does not exist,
two changes at one time, a priority outside 1 to 16, a date that cannot exist (February 30, a weekday that is not the date's),
a range that ends before it starts (the week of the month is 1 to 9: 7 to 9 are newer editions' codes and are written back as read, though `value_at` leaves them undecided), an exception that names an object that is no Calendar, values of more than one type in
one schedule (`Null` is allowed everywhere; the effective period is written whatever the values elsewhere), a text that holds
U+FFFD (its octets were no valid UTF-8 when it was read, and writing it back would change it), a week without seven days, more than `MAX_SCHEDULE_ELEMENTS` elements. A
`Schedule` or `Calendar` whose `complete` is false is refused (`NotComplete`): writing it back would delete what could not
be read. **Changes out of order are refused, not sorted** (`OutOfOrder`): the program that wrote them in that order meant
something, and an order that the caller did not choose would be a change that the caller did not ask for. Wildcards in
dates are written as they are (month 13 and 14, day 32, 33 and 34, any field 255) and read back as they were.

**Arrays and lists.** The week and the exceptions are arrays. Each goes in one request when it fits the largest APDU of
the device (`Device.max_apdu`, 480 if not known), else **element by element**: the week as seven days, the exceptions in an
order that never takes away an exception that is to stay. Before it writes the exceptions in pieces the library **reads the
length that the device has** (ReadProperty of array index 0); if that fails, nothing is sent and the call fails. A longer
array is given its length first (WriteProperty of **index 0**, only when the length changes; not every device allows it) and
then its elements from the last to the first, so that an exception that moves to a later place is written there before its
old place is written over. A shorter array has its elements written from the first, and its length **last**: at no moment is
an exception that is to stay missing from the device. If the device refuses the length at the end, the last exceptions are
there twice (the report shows `0: Refused` after all elements `Accepted`); read the property back and write again, or write
the length by hand with `Client.write`. A write of the whole array in one request is a single request and changes the
length with it. `Day(n)` and `Exception(n)` write one element that exists and never change a length. A calendar's
`Date_List` is a list, which WriteProperty cannot write in pieces: it goes whole in one request, and a list that does not fit
is `Error.TooLarge`, never cut. An element that does not fit alone is `TooLarge` too, before anything is sent. Segmented
requests are not used.

**What came of it.** `write_schedule` returns a `WriteReport`: one `PieceReport` for each request it was to send, in the
order it sent them, with its array `index` (`.None` for the property whole, 0 for the length) and a `PieceState`: `Accepted`,
`Unconfirmed` (no answer, a socket that failed, or an answer that could not be read: it may have been written), `Refused(error)`
(the device's own Error, Reject or Abort; an Abort ends the transaction, and the standard does not promise for every reason that
nothing was done first) or `NotSent`. A write in pieces **stops at the first piece that is not accepted**, so the report says
exactly which elements were written and which were not; `report.is_done()` is true when all were accepted. `write_calendar`
returns a `WriteOutcome` as `Client.write` does. `Schedule.check_write(schedule, part, device)` and
`Calendar.check_write(calendar, device)` make the checks above, and the size check, without sending anything (the reader's
dry run uses them); they are the same function that the write runs first.

**Never by itself.** Each request is sent `Options.write_attempts` times, which is once ([writing](writing.md)); a piece without
an answer is `Unconfirmed` and the library neither sends it again nor reads the property back. Reading back is the caller's, as in
the example above (`read_schedule` again, then compare). A write in pieces that stopped is finished by the caller reading what
is there and writing again.

The octets are those of clause 21 (BACnetDailySchedule, BACnetSpecialEvent, BACnetCalendarEntry, BACnetDateRange). They are
tested twice: written and read back for every shape (a date, a range, a week and day, every wildcard; an exception by date,
range, week and day, or calendar), and as octets worked out by hand, because an encoder and a decoder could be wrong together.

## The reader

```sh
bacnet_reader schedule ADDRESS schedule,1 [--at "2026-11-02 06:00"] [--bind IP] [--port N]
bacnet_reader schedule ADDRESS calendar,1
bacnet_reader schedule-day ADDRESS schedule,1 monday "06:00=21.5,18:00=17" [--yes]
bacnet_reader schedule-exception ADDRESS schedule,1 "00:00=17" --date 2026-12-25 --priority 3 [--position N] [--yes]
bacnet_reader calendar-dates ADDRESS calendar,1 "2026-12-25,2026-12-24..2027-01-02" [--yes]
```

The first shows the effective period, the default, what it controls, the week day by day, the exceptions by number and the
value, at `--at` (the device's date and time) or at the device's own clock; the calendars that the exceptions name are
read for that. The second lists the dates of a Calendar. Problems, and calendars that cannot be read (with the reason), are
lines on stderr. Outside the effective period the value line says "not active".
The first two only read. The other three set one day of the week, add or replace one exception (`--date` a date or a range,
or `--calendar`), or replace all dates of a calendar, as `write` does: they read, show `before` and `will write`, and write
only with `--yes`, then read again and show `after`. A schedule or calendar that was not read whole is refused. Values take the
type of the schedule's first value that is not null (`null` lets go), so a schedule with nothing to take a type from only
takes `null`. The dates `*-12-25`, `*-odd-*` and `*-even-last` work; a week and day, the effective period and the default value
are written by the library and not by the reader. `schedule-exception` without `--position` writes the whole array again: it says so and
lists the exceptions that are written again unchanged. The dry run makes the same checks as the write (`Schedule.check_write`), and `after` says when the
schedule or calendar cannot be read whole instead of showing a part.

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

Writing: in memory (`write_schedules_tests.blood`, `schedule_check_tests.blood`, `schedule_encode_tests.blood`,
`simulated/schedule_array_tests.blood` (a device that holds the exceptions and is stopped after each possible piece: every exception that stays is
there at every moment, for a longer and a shorter array) and `simulated/schedule_writes_tests.blood`: accepting, refusing, silent and narrow devices, a refusal in the middle of a write
in pieces) and with the frames of the answers changed (`schedule_mutation_tests.blood`). Against the reference devices
(`tests/schedules.sh`): **both take a new Monday and an exception** from `bacnet_reader`, and bacnetio reads them back. **The
server of bacnet-stack refuses the dates of its Calendar** (`write-access-denied`) and **bacnetio's plant has no Calendar**,
so writing a Date_List is tested in memory only. Neither device was asked to take an exception by calendar, by range or by
week and day, or a week that does not fit one request.
