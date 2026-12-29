# Files

Part of the [README](../README.md). A File object holds a program, a parameter set or a backup of a device. Its content
is read with AtomicReadFile (ASHRAE 135, clause 14.1), which changes nothing in the device. Writing files is not
there yet.

## The properties of a file object

`File_Access_Method` says how the file is read: by position in octets (stream access, 1) or record by record (record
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

## From the command line

`bacnet_reader file ADDRESS file,N` writes the file to standard output, or with `--output` into a local file, once all
of it has arrived. A local file that is there is replaced only with `--overwrite`. Each record of a record file ends
with a line break, added where the record has none, so the records of a binary file cannot be told apart there.
`--max-octets` is the limit, 16 MiB unless said otherwise.

## What it was tried against

`tests/files.sh` compares what is read with bacnetio: the record file of its simulated plant, and a stream file of
20,000 octets of the server of bacnet-stack, which is also compared with the file on its disk. Neither has a record
file longer than one answer or answered in segments: that is tested in memory only. No real device was tried.
[`bacnet.Fake`](fake.md) has no files.
