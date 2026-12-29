# Files

Part of the [README](../README.md). A File object holds a program, a parameter set or a backup of a device. Its content
is read with AtomicReadFile (ASHRAE 135, clause 14.1), which changes nothing in the device, and written with
AtomicWriteFile (clause 14.2), which does ([writing a file](#writing-a-file)).

## The properties of a file object

`File_Access_Method` says how the file is read and written: by position in octets (stream access, 1) or record by record (record
access, 0). The others are read with `Client.read` as any property.

```rust
fn describe_a_file(mut client: bacnet.Client, device: bacnet.Device, file: bacnet.ObjectId) -> Vec<str> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let lines: Vec<str> = []
    for property in [bacnet.PROPERTY_FILE_ACCESS_METHOD, bacnet.PROPERTY_FILE_SIZE, bacnet.PROPERTY_FILE_TYPE, bacnet.PROPERTY_READ_ONLY] {
        let values = client.read(device, file, property, .None)?
        lines.push("${bacnet.property_name(property)}: ${bacnet.Value.show_property_list(values, file.kind(), property)}")
    }
    lines
}
```

## The whole file

```rust
fn fetch_a_file(mut client: bacnet.Client, device: bacnet.Device, file: bacnet.ObjectId) -> Vec<u8> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    client.read_file(device, file, 1_000_000)?
}
```

`Client.read_file` is for stream access, `Client.read_record_file` for record access (it gives the records as the
device keeps them). Both ask piece by piece until the device says the file ends:

- A piece of a stream fits one APDU of the device (its Max_APDU_Length_Accepted, 480 when it did not say) and of
  `Options.max_apdu`; records are asked 16 at a time. An answer in segments is put together as for any request. A
  piece the device cannot answer is asked for again, half as long.
- The last argument is the most you are willing to take; a longer file is `Error.TooLarge`. For records it counts
  their octets and one more for each record. File_Size is not asked and not believed.
- A device that gives nothing without saying the file ends, starts elsewhere or gives more than asked is
  `Error.BadMessage`.
- A file cannot be read beyond the position 2,147,483,647, which is the largest the request can name.

**A file that changes while it is read** gives pieces of different states, and the result may be none of them:
AtomicReadFile is atomic for one request only. Where that matters, compare File_Size and Modification_Date before and
after, or read twice.

## One piece

`Client.read_file_octets` and `Client.read_file_records` ask once, from a position or a record counting from 0, and say
whether the file ends there.

```rust
fn first_octets(mut client: bacnet.Client, device: bacnet.Device, file: bacnet.ObjectId) -> Vec<u8> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    client.read_file_octets(device, file, 0, 64)?.octets
}
```

## Writing a file

A write changes the device: the rules of [writing](writing.md) hold. Nothing is written unless you call one of the four
functions below, it goes only to the one device and the one File object you name (never the wildcard, never a
broadcast), and a request is never segmented.

```rust
fn store_a_file(mut client: bacnet.Client, device: bacnet.Device, file: bacnet.ObjectId, content: Vec<u8>) -> bacnet.FileWriteReport needs { bacnet.Wire } fails { bacnet.Error } {
    client.write_file(device, file, bacnet.FileStart.At(0), content.view_of())?
}
```

`Client.write_file` (stream access) and `Client.write_record_file` (record access) write a content from a place on, in as
many requests as the largest APDU of the device (`Device.max_apdu`, 480 octets if not known) asks for. A place is
`FileStart.At(n)`, the octet or record counting from 0, or `FileStart.Append`, the end of the file (the start -1 of the
service). A record is never split between requests.

**A write that stops in the middle leaves a mixed file in the device**: a part of the new content and, after it, what was
there before, or nothing. AtomicWriteFile is atomic for one request only, and there is no way to take the earlier ones
back. Keep what the file held (read it first) where that matters, and do not let a device use a half-written file.

The `FileWriteReport` says how far it came:

- `written`: how many octets or records of your content, from its beginning, the device said it wrote.
- `position`: where it put the first piece, `.None` when it accepted none or did not say.
- `state`: `Accepted` when all is written. Else what became of the next piece, and nothing after it was sent:
  `Refused(error)`, the device said no; `Unconfirmed`, no answer, a socket that failed or an answer that cannot be read,
  so **the piece may or may not have been written**.
- `unsettled`: how long that piece is.

A piece without an answer is not sent again unless `Options.write_attempts` says so ([why](writing.md#sending-again)).
**An append is sent once whatever it says**: every repeat that arrived would append the piece once more. So after an
`Unconfirmed` append, read the end of the file before you append again.

Before the first request, the whole content is checked. These fail the call and nothing is sent: an object that is no
File, a device that is a broadcast address, no octets or records, and a start beyond 2,147,483,647
(`Error.OutOfRange`); a record that does not fit a request alone (`Error.TooLarge`). Whether the file is read-only or
has the other access method is for the device to say.

## One piece of a write

`Client.write_file_octets` and `Client.write_file_records` send one request with all you give them (`Error.TooLarge` when
that does not fit). They give `FileWriteOutcome.Written(position)` or `Unconfirmed`, and fail with the device's refusal,
as `Client.write` does. An answer that names another position than the one asked for, or the other access method, is
`Error.BadMessage`. The position of an append is `.None` when the device answers with the -1 of the request, as the
server of bacnet-stack does.

```rust
fn append_a_line(mut client: bacnet.Client, device: bacnet.Device, file: bacnet.ObjectId) -> bacnet.FileWriteOutcome needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    client.write_file_records(device, file, bacnet.FileStart.Append, [std.bytes.of_str("fan stop;23:00;")])?
}
```

## Shortening a file

AtomicWriteFile writes over a file and behind its end; the standard gives it no way to make a file shorter. That is a
plain write of a property: File_Size for a stream, Record_Count for records, where the device lets it be written. Read it
afterwards: a device may refuse, or take only some values.

```rust
fn empty_a_file(mut client: bacnet.Client, device: bacnet.Device, file: bacnet.ObjectId) -> bacnet.WriteOutcome needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    client.write(device, file, bacnet.PROPERTY_FILE_SIZE, .None, [bacnet.Value.Unsigned(0)], .None)?
}
```

A device may also drop what follows on its own: the server of bacnet-stack begins a stream file anew with every write at
position 0 (so a whole file written from 0 has just the new length, and a short piece written at 0 leaves only that
piece). The standard does not ask for that; do not rely on either behaviour.

## From the command line

`bacnet_reader file ADDRESS file,N` writes the file to standard output, or with `--output` into a local file, once all
of it has arrived. A local file that is there is replaced only with `--overwrite`. Each record of a record file ends
with a line break, added where the record has none, so the records of a binary file cannot be told apart there.
`--max-octets` is the limit, 16 MiB unless said otherwise.

`bacnet_reader write-file ADDRESS file,N INPUT` writes the local file INPUT into the File object: from octet or record 0,
from `--start N`, or at the end with `--append`. Without `--yes` it prints what it would write and the File_Size, and
writes nothing. With `--yes` it prints how far it came and the File_Size again, and exits with 1 unless all was
accepted. For a record file each line of INPUT is one record, without its line break. To shorten a file there is
`bacnet_reader write ADDRESS file,N SIZE --property file-size` (or `record-count`), with `--yes`.

## What it was tried against

`tests/files.sh` compares what is read with bacnetio: the record file of its simulated plant, and a stream file of
20,000 octets of the server of bacnet-stack, which is also compared with the file on its disk. Neither has a record
file longer than one answer or answered in segments: that is tested in memory only.

It then writes to both and puts the files back. bacnetio's plant takes records at a position and appended, 80 records in
several requests, and Record_Count to shorten; its File_Size is read-only. The server of bacnet-stack takes octets at a
position and appended; it answers an append with -1, begins the file anew at position 0, and takes only 0 as File_Size.
No real device was tried. [`bacnet.Fake`](fake.md) has no files.
