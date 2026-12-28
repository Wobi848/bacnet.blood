# Trend logs

Part of the [README](../README.md). A Trend Log or Trend Log Multiple object keeps records that the device made itself;
they are read with ReadRange (ASHRAE 135, clause 15.8), which changes nothing in the device.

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

## Limits

No Event Log, no setup of a log (start, stop, clear). The tests read bacnetio's Trend Log and Trend Log Multiple and
the Trend Log of bacnet-stack's server ([testing](testing.md)); status and clock records, failures, sequence numbers
that start over and ranges by time are checked in memory only. Never tried on real equipment.
