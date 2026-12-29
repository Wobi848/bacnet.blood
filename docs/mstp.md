# MS/TP: the trial

Part of the [README](../README.md). The library has no MS/TP yet. This page is the answer of the trial the
[roadmap](roadmap.md) puts first: can a program in plain Blood 0.0.26, without `ffi` and without C, be a station on a
BACnet MS/TP trunk? The program is in `examples/mstp_trial`.

## Answer

**Yes, as far as software can show it.** A program in plain Blood opened a serial device, joined the token ring of
`simulated_mstp` of [bacnetio](https://github.com/Wobi848/bacnetio) as station 6, found the device (Who-Is, I-Am),
and read the name and present value of an analog input through `bacnet.Client`. It answered far within the 15 ms a
master has (T_usage_delay).

**Not shown: a real line.** Everything was measured over pseudo-terminals. They have no baud rate, no USB adapter and
no RS-485 direction switch. Which speeds work on a trunk is known only after a test with an adapter.

## Numbers

Linux x86-64, 20 cores, two `socat` pseudo-terminals. The time is from the writing of a Poll For Master to the first
octet of the Reply To Poll For Master, taken at the asking end, so it holds both ways through `socat` and is more than
the station itself needs. The load was 10 busy loops (half of the cores) beside the little that ran anyway.

| 5,000 polls | median | 99.9 % | maximum | over 15 ms |
|---|---|---|---|---|
| idle | 0.28 ms | 0.93 ms | 1.06 ms | 0 |
| 10 cores busy | 0.04 ms | 0.28 ms | 0.43 ms | 0 |

No answer was missing or wrong. How late a wait on a silent port ended (idle; under load it was less):

| Wait | times | median late | maximum late | what it is for |
|---|---|---|---|---|
| 1 ms | 1,000 | 0.24 ms | 0.51 ms | T_turnaround, and silences inside a frame (T_frame_abort) |
| 10 ms | 200 | 0.26 ms | 0.39 ms | T_slot |
| 500 ms | 10 | 0.73 ms | 0.82 ms | T_no_token |

With `simulated_mstp` and 10 cores busy, the simulator passed the station the token 2,254 times in 12 s, and the
station passed it back every time.

## What a pseudo-terminal does not show

- **The baud rate.** Octets arrive at once. At 9600 baud a frame of 500 octets takes over half a second on the line,
  and `write_all` returns before it has left.
- **The latency timer of USB adapters.** An adapter may hold received octets back before it passes them on. FTDI
  chips wait 16 ms by default, which alone is more than T_usage_delay; Linux offers the timer as a file in `/sys`
  that root can set. Other chips differ. None was measured.
- **The direction switch of RS-485.** An adapter has to switch between sending and receiving by itself (`std` has no
  call for the kernel's RS-485 mode), and some echo what they send.
- **T_turnaround.** A station must not send before 40 bit times have passed after the last octet it received (4.2 ms at
  9600). The trial answers at once, which the simulator accepts and a real line need not.

## What Blood 0.0.26 offers, and what is missing

`std.sys.Fs.open(port, .ReadWrite)`, `std.sys.Poll` on the descriptor with a timeout in nanoseconds,
`std.sys.Fs.read_some` and `write_all` work on a serial device. Missing:

- **Speed and raw mode** (termios). Set them before: `stty -F PORT raw -echo 38400 clocal`. On a pseudo-terminal,
  `stty` of coreutils 9.7 takes 9600, 19200, 38400, 57600 and 115200 and refuses **76800**, which is one of the
  speeds of the standard. On a USB adapter (CH343, nothing on the bus) a first try saw the same, and the setting
  stayed after closing.
- **`O_NOCTTY`.** `OpenHow` has no such choice. A program that leads its session and has no terminal (a service) takes
  the port as its controlling terminal; when the line hangs up, SIGHUP ends it. Seen: under `setsid` the port became
  the controlling terminal, and closing the other end ended the program with status 129. A program that is not the
  session leader is not affected; one that is can watch SIGHUP with `std.sys.Signals` (not tried).
- **Non-blocking reads.** The only non-blocking `OpenHow` reads only. `std.os.set_nonblocking` needs `std.os.Libc`,
  which means `ffi`. It is not needed: the trial reads only after the poller saw octets, and a read of a raw terminal
  then returns what is there.

## Recommended design for 0.4.0

- **A package of its own** in this repository (`bacnet_mstp`) that depends on `bacnet`. `bacnet.Wire`, `Datagram` and
  `Client` are public, and the trial used them from outside the library without a change to it. The library keeps its
  `caps`; only those who use MS/TP grant `.Fs`.
- **The frames and the master node are pure code**, tested without a port, as `frame.blood` and `station.blood` of the
  trial begin it.
- **The station runs in a thread of its own** and hands data to the `Wire` layer through channels. The trial's layer
  takes part in the ring only while the client waits for data: a program that pauses between two calls drops off the
  trunk. `std.sys.Thread` and `std.sys.Waker` look made for this; neither was tried.
- **The caller sets the port with `stty`** and tells the station the speed, which it needs for T_turnaround and for the
  time its own frames take (the wait for a reply starts after the last octet has left).
- **Listen first, join when asked**, as the roadmap says.

## What the trial's station leaves out

It is not a master node of clause 9.5: it makes no lost token, polls for no other master, passes the token back to the
station it came from (right for a ring of two only), has no retry of a token, no detection of a second station with its
address, no extended frames, and leaves a request from another station unanswered. It must not be put on a trunk that
is in use.

## Running it

Only against the simulator, inside a network namespace (`unshare -Urn`).

```sh
blood build mstp_trial.main -o mstp_trial
# in the folder of bacnetio; it prints the name of its pseudo-terminal
cargo run --example simulated_mstp -- 5
stty -F /dev/pts/N raw -echo 38400 clocal
./mstp_trial read /dev/pts/N 6
```

For the times, `socat pty,raw,echo=0,link=a pty,raw,echo=0,link=b` makes a pair; `mstp_trial answer b 5 60` is the
station, `mstp_trial ask a 5 5000` and `mstp_trial timer a` measure.
