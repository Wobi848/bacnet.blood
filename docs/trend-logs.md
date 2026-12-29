# Trend logs and event logs

Part of the [README](../README.md). A Trend Log or Trend Log Multiple object keeps records that the device made itself;
they are read with ReadRange (ASHRAE 135, clause 15.8), which changes nothing in the device. An Event Log keeps the events of a device the same way: [see below](#event-logs).

```rust
fn read_a_trend(mut client: bacnet.Client, device: bacnet.Device, log: bacnet.ObjectId) -> Vec<str> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let lines: Vec<str> = []
    for record in client.read_log(device, log)?.records {
        if record.entry is .Data(values) { lines.push("${record.time.show()} ${std.text.join([value.show() for value in values], ", ")}") }
    }
    lines
}
```

`Client.read_log` gives every record the log holds, the oldest first, and `has_gap` when the device overwrote records
before they could be read. It fails with `Error.TooLarge` for a log of more than `MAX_LOG_RECORDS` (65,536) records.

## Piece by piece

```rust
fn count_the_newest(mut client: bacnet.Client, device: bacnet.Device, log: bacnet.ObjectId) -> u64 needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let cursor = bacnet.LogCursor.newest(log, 100)
    let count: u64 = 0
    while !cursor.is_finished() {
        count += client.read_next_log_records(device, mut cursor, bacnet.RECORDS_PER_REQUEST)?.len()
    }
    count
}
```

`LogCursor.new(log)` starts at the oldest record, `LogCursor.newest(log, n)` reads the newest `n` only. The first call
of `read_next_log_records` reads Record_Count and Total_Record_Count; the records that are there then are read, by
their sequence numbers, and records written later are not waited for. When the buffer is full and the device
overwrites records while they are read, `cursor.has_gap` is set: nothing is skipped without saying so. An answer that
is too large for the device is asked for again with half as many records. A failed call leaves the place as it was.

## A record

`LogRecord` has the device's local `time` (a `DateTime`), the `entry` and, in a Trend Log that keeps them,
`status_flags`. The entry is one of:

- `.Data(values)`: one `LogValue` for a Trend Log, one per logged property for a Trend Log Multiple, in the order of
  its Log_DeviceObjectProperty (which the library does not name for you). A `LogValue` is a `Value`, or `Failed` with
  the device's error.
- `.Status(status)`: the log was disabled, purged or interrupted.
- `.TimeChange(seconds)`: the device's clock was set.

## Other ranges

`client.read_log_records(device, log, range)` is one ReadRange and returns a `LogPage` with the flags of the answer;
`range` is `.Some(bacnet.RangeBy.Position { index, count })`, `.Sequence { number, count }`, `.Time { time, count }` or
`.None` for the whole buffer. A negative count reads towards the older records. `client.read_range` is the same for any
list property of any object and gives the items as `Value`s.

## Event logs

An Event Log (object type 25, clause 12.27) keeps what a device reported of its alarms and events: a record is the time, and either a whole event notification (the
parameters of a ConfirmedEventNotification-Request, clause 13.8, as the device would have sent them to a recipient), a change of the log itself or a change of the clock.
It is read with the same ReadRange, the same `LogCursor` and the same steps as a trend log; only the records differ.

```rust
fn list_the_events(mut client: bacnet.Client, device: bacnet.Device, log: bacnet.ObjectId) -> Vec<str> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let lines: Vec<str> = []
    for record in client.read_event_log(device, log)?.records {
        match record.entry {
            .Notification(event) => lines.push("${record.time.show()} ${event.object.show()} ${event.to_state.show()} ${bacnet.event_type_name(event.event_type)} ${event.message ?? ""}")
            .Unreadable(why) => lines.push("${record.time.show()} unreadable: $why")
            _ => {}
        }
    }
    lines
}
```

| Trend log | Event log |
|---|---|
| `Client.read_log(device, log)` and `TrendLog` | `Client.read_event_log(device, log)` and `EventLog` (`records`, `has_gap`) |
| `Client.read_next_log_records(device, cursor, per_request)`, `RECORDS_PER_REQUEST` | `Client.read_next_event_records(device, cursor, per_request)`, `EVENT_RECORDS_PER_REQUEST` (10: a notification is larger than a value) |
| `Client.read_log_records(device, log, range)` and `LogPage` | `Client.read_event_log_records(device, log, range)` and `EventLogPage` |
| `LogCursor.new(log)`, `LogCursor.newest(log, n)` | the same, unchanged |

Paging, the cursor, `has_gap`, the halving of a request that is too large, the count that a device gives and the limit of `MAX_LOG_RECORDS` (65,536, `Error.TooLarge`) are the code
of the trend logs, not a copy of it: the functions of one kind refuse the object of the other (`Error.OutOfRange`, nothing sent). A log of thousands of records is read ten at a time and
a segmented answer is put together as for any other request; a device that says it holds records and gives none fails, as for a trend log.

An `EventLogRecord` has the `time` (a `DateTime`, the device's local time) and an `entry`:

- `.Notification(event)`: an `EventNotification` as the alarm services give it ([alarms](alarms.md)): the process, the device, the object, the time stamp, the class, the priority, the
  event type (`event_type_name` gives its name), the message, the notify type, the states before and after and the typed values. `event.confirmed` is true.
- `.Status(status)`: the log was disabled, purged or interrupted. `.TimeChange(seconds)`: the device's clock was set.
- `.Unreadable(why)`: **the datum of this record cannot be read** (a notification that is cut off, lacks a field or holds a value this library does not read). It is the problem of
  that record: the records before and after it are kept. A record whose time or framing cannot be read fails the page (`Error.BadMessage`), as for a trend log, because what follows could not be told from it.

## Limits

No setup of a log (start, stop, clear, a trigger), no Audit Log; a record is read, never written. The tests read bacnetio's Trend Log and Trend Log Multiple and
the Trend Log of bacnet-stack's server ([testing](testing.md)). **Event logs:** only bacnetio's plant has one. bacnetio cannot export its records (it reads the buffer with ReadProperty, which a
Log_Buffer refuses), so what it witnesses is the record count, and the four records are compared with what the plant is built to hold; the server of bacnet-stack 1.8.0 has none (it answers
`unknown-object`). Segmented answers, thousands of records, a notification that cannot be read, a record count that lies and changed frames are checked in memory only, as are status and clock records,
failures, sequence numbers that start over and ranges by time. Never tried on real equipment.
