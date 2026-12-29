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

A device that cannot send the exceptions, the week, the date list or the references whole (it aborts, or says the answer is
too large) is not given up: an array (the week, the exceptions) is read by index, the length first, and a list (the
dates, the references) by position with ReadRange, 16 elements at a time and fewer when that is still too much. Not more than
`MAX_SCHEDULE_ELEMENTS` (256) elements are read piece by piece; a longer one is read as far as that and is a problem, so
that the schedule or calendar is not complete. A device that does not answer, cannot be reached, or has no such object
fails the whole call, as `Client.read` does; an object of another type fails with `Error.OutOfRange` and nothing is
sent. `client.read_local_time(device)` gives the clock the schedules of the device go by (Local_Date and Local_Time).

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
those the caller has read for the exceptions that name one. The answer is `ScheduleNow.Value { value, source }`, with
the source (`OutsideEffectivePeriod`, `Default`, `Weekly { weekday }` or `Exception { index, priority }`), or
`ScheduleNow.Unclear(why)`. The rules it follows, from clause 12.24 of ASHRAE 135:

- Outside the effective period (its first and last day are in it) the schedule has its default value. A bound that is all
  wildcards means no bound.
- On a day for which exceptions apply, the one with the lowest priority number counts (1 is the highest), and in it the
  latest change that has come. An exception applies on the dates of its entry or, when it names a Calendar, on
  any date of that calendar. A date entry matches field by field with its wildcards (month 13 odd, 14 even; day 32 the last
  day of the month, 33 odd, 34 even); a week of the month is 1 for the days 1 to 7, 2 for 8 to 14 and so on to 5.
- Otherwise the changes of the day of the week count, the latest that has come. A change counts from its own time on, to
  the hundredth of a second. A day does not take over the last value of the day before.
- Where nothing has come, the schedule has its default value.

What it does **not** decide, and says so with `Unclear` instead of guessing; there is no test that says otherwise:

- a schedule that was not read whole, or a moment that is not one existing date and time (a wildcard, February 30, 24:00);
- an exception that names a Calendar that was not given, or was not read whole;
- a date range of which one bound is only partly a wildcard, and a date entry with a code the function does not know, among
  them the code 6 of the week of the month (the last seven days), whose reading is not settled here;
- two exceptions of the same priority on the same day;
- an exception that applies to the day but has no change yet at this time: the standard's rule for what counts then is not
  settled here, so the function does not fall back to a lower priority or to the week;
- two changes of one list at the same time, and a change time with a wildcard;
- nothing applies and the schedule has no default value;
- what a change to `Null` does: it is given as `Value.Null`, and that it lets go of what the schedule controls is
  not worked out.

The cases of the tests are written out by hand (the week boundary from Sunday to Monday, the second at which a change
counts, the first and last day of a period, leap years, the wildcards above).

## The reader

```sh
bacnet_reader schedule ADDRESS schedule,1 [--at "2026-11-02 06:00"] [--bind IP] [--port N]
bacnet_reader schedule ADDRESS calendar,1
```

The first shows the effective period, the default, what it controls, the week day by day, the exceptions by number and the
value, at `--at` (the device's date and time) or at the device's own clock; the calendars that the exceptions name are
read for that. The second lists the dates of a Calendar. Problems and calendars that cannot be read are lines on stderr.
Neither writes anything.

## What was checked

In memory, with a device built octet by octet (`simulated/schedules_tests.blood`): all properties, a device that
sends too much for one answer, a day and an exception that cannot be read, no exceptions, silence, no such object, an
exception schedule of 100,000 exceptions and a date list that never ends, and the frames changed (`schedule_mutation_tests.blood`).
Against the reference devices (`tests/schedules.sh`, [testing](testing.md)): bacnetio's plant (a week from Monday to
Friday) and the server of bacnet-stack (an empty week and a Calendar without dates) are read, the week and the number of
exceptions are compared with what bacnetio reads, and the value for the device's own clock with the Present_Value
the device reports. **No reference device has an exception or a calendar with dates**, so exceptions and calendar dates
were checked in memory only; never tried on real equipment.
