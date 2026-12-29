# Names instead of numbers

Part of the [README](../README.md). A device sends numbers: property 28, unit 62, a bit string for the status flags. These
functions turn them into the words of the standard (ASHRAE 135, clause 21) and back. They are pure: no network, no `Client`.

```rust
fn status_line(mut client: bacnet.Client, device: bacnet.Device, object: bacnet.ObjectId) -> str needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let kind = object.kind()
    let present = client.read(device, object, bacnet.PROPERTY_PRESENT_VALUE, .None)?
    let units = client.read(device, object, bacnet.PROPERTY_UNITS, .None)?
    let flags = client.read(device, object, bacnet.PROPERTY_STATUS_FLAGS, .None)?
    let value = bacnet.Value.show_property_list(present, kind, bacnet.PROPERTY_PRESENT_VALUE)
    let unit = bacnet.Value.show_property_list(units, kind, bacnet.PROPERTY_UNITS)
    "$value $unit, ${bacnet.property_name(bacnet.PROPERTY_STATUS_FLAGS)}: ${bacnet.Value.show_property_list(flags, kind, bacnet.PROPERTY_STATUS_FLAGS)}"
}
```

On an analog input that reads 21.5 °C and has no flag set, `status_line` gives `21.5 °C, status-flags: none`.

| Function | What it does |
|---|---|
| `property_name(number)` | `28` is `description`; a number without a name (a vendor's, 512 and up) is shown as the number |
| `property_number(text)` | the name (`present-value`) or a number (`85`) to the number, for a command line; `.None` for anything else |
| `unit_symbol(number)` | `62` is `°C`, `19` is `kWh`, `135` is `m³/h`, `98` is `%`; a unit without a symbol is shown by its name |
| `unit_name(number)`, `unit_number(text)` | the name of the standard (`degrees-celsius`) and back; unknown and vendor units stay numbers |
| `state_name(property, number)`, `state_value(property, name)` | the enumeration that a property holds: event state, reliability, polarity, notify type, system status, segmentation, object type, units and more (`.None` when the property holds none or the number has no name) |
| `error_class_name`, `error_code_name`, `reject_reason_name`, `abort_reason_name` | the names of clause 18; `Error.show` uses the first two, and adds the name of a reject or abort reason behind its number |
| `Value.show_property(object_type, property)` | a value as a person reads it: units as the symbol, states by name, the present value of a binary object as `inactive` or `active`, status flags, event enable, limit enable, supported services and supported object types as the names of the bits that are set (`none` when no bit is) |
| `Value.show_property_list(values, object_type, property)` | the same for several values, with commas |

`Value.show` and its text are as they were: it shows an enumeration as its number and a bit string as bits.

The constants `PROPERTY_DESCRIPTION`, `PROPERTY_UNITS`, `PROPERTY_STATUS_FLAGS`, `PROPERTY_EVENT_STATE`, `PROPERTY_OUT_OF_SERVICE`,
`PROPERTY_RELIABILITY`, `PROPERTY_NUMBER_OF_STATES`, `PROPERTY_STATE_TEXT`, `PROPERTY_ACTIVE_TEXT`, `PROPERTY_INACTIVE_TEXT`,
`PROPERTY_COV_INCREMENT`, `PROPERTY_HIGH_LIMIT`, `PROPERTY_LOW_LIMIT` and, for a device, `PROPERTY_FIRMWARE_REVISION`,
`PROPERTY_APPLICATION_SOFTWARE_VERSION`, `PROPERTY_MODEL_NAME`, `PROPERTY_VENDOR_NAME`, `PROPERTY_VENDOR_IDENTIFIER`, `PROPERTY_LOCATION`,
`PROPERTY_SEGMENTATION_SUPPORTED`, `PROPERTY_OBJECT_TYPE`, `PROPERTY_PRIORITY_ARRAY` and `PROPERTY_RELINQUISH_DEFAULT` exist because most programs that
show a point need exactly these (each has its reason in `property_ids.blood`); any other property is written as its number with
`property_name` beside it.

## What is deliberately not named

- A property whose type depends on the object (the present value of a multi-state object is a number, from 1) stays a number.
  Its words are in the device (the state texts), and this library does not read them for you yet: read
  `PROPERTY_STATE_TEXT` (an array, element 1 is the first state) and `PROPERTY_ACTIVE_TEXT` / `PROPERTY_INACTIVE_TEXT` yourself.
- Numbers the standard does not name stay numbers: the gaps (property 18, error code 33), everything of a vendor, and what a
  later edition adds. Only the enumerations listed above are named; those of life safety, access control, lifts and
  lighting are not, so far.
- The object types `date-pattern-value`, `datetime-pattern-value` and `time-pattern-value` keep the spelling `ObjectId.show` has always
  written, with hyphens.

How the tables were checked is in [testing](testing.md#the-tables-of-names).
