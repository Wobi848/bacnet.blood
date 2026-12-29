# MS/TP: the trial

Part of the [README](../README.md). The library has no MS/TP yet. This page is the answer of the trial the
[roadmap](roadmap.md) puts first: can a program in plain Blood 0.0.26, without `ffi` and without C, be a station on a
BACnet MS/TP trunk? The program is in `examples/mstp_trial`.

## Answer

**Yes, as far as software can show it.** A program in plain Blood opened a serial device, joined the token ring of
`simulated_mstp` of [bacnetio](https://github.com/Wobi848/bacnetio) as station 6, found the device (Who-Is, I-Am),
and read the name and present value of an analog input through `bacnet.Client`. It answered far within the 15 ms a
master has (T_usage_delay).

**And the station can run in an OS thread of its own**, so that it keeps its place in the ring while the program does
something else ([below](#the-station-in-a-thread-of-its-own)).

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

## The station in a thread of its own

`mstp_thread.blood` is a second `bacnet.Wire` layer, beside the one that works only while `receive` waits. A thread
from `std.sys.Thread` opens the port and runs the station; it waits with one `std.sys.Poll` for octets and for a
`std.sys.Waker`. `send` puts the datagram into a queue (4) and wakes the thread, `receive` waits on a queue (16).
When a queue is full, **the newest is dropped** and counted. The end of the layer closes the outgoing queue, wakes and
joins the thread, which closes the port. An error of the port ends the thread; `receive` and `send` then fail with it.

The same machine, 5,000 polls per line, while the main thread did its work for the whole time. "Loaded" is 9 busy
loops of other processes beside it, so at most half of the cores were busy with the test.

| main thread | other load | median | 99.9 % | maximum | over 15 ms | unanswered |
|---|---|---|---|---|---|---|
| sleeps | none | 0.14 ms | 0.81 ms | 1.08 ms | 0 | 0 |
| computes | none | 0.13 ms | 0.64 ms | 0.75 ms | 0 | 0 |
| computes and allocates (up to 2 MB) | none | 0.18 ms | 0.64 ms | 0.69 ms | 0 | 0 |
| sleeps | 9 loops | 0.04 ms | 0.28 ms | 2.28 ms | 0 | 0 |
| computes | 9 loops | 0.04 ms | 0.32 ms | 4.20 ms | 0 | 0 |
| computes and allocates | 9 loops | 0.05 ms | 0.66 ms | 1.38 ms | 0 | 0 |

**Nothing in Blood's runtime was seen to stop the station**: neither a main thread that never waits nor one that takes
and frees memory without a pause made it late. This is a measurement of seconds on a lightly loaded and a half loaded machine,
not a guarantee; on a machine with every core busy, or without any scheduling priority for the station, it was not
tried.

Against `simulated_mstp` the program read a value, slept 5 s and read it again. In the pause the station received 929
tokens and no Poll For Master: it never left the ring. When the pseudo-terminal was taken away, a waiting `receive`
failed and the program ended at once.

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
`std.sys.Fs.read_some` and `write_all` work on a serial device, and `std.sys.Thread`, `Waker` and `std.sync.Channel`
work together as the thread needs them. The thread's function states its services with `needs` (it cannot provide
`std.sys.Host`), and a layer holds what it has to end in one `let` with its `defer`. Missing:

- **Speed and raw mode** (termios). `std` has no call for them, but a program in Blood can make the system call itself:
  an `extern service` with the one symbol `ioctl` (`TCSETS2` with `BOTHER`, which takes any speed as a number). Tried on
  Linux x86-64 on a pseudo-terminal with 8 data bits, no parity and 1 stop bit, which is what MS/TP uses: 1200, 9600, 19200, 38400,
  **76800**, 115200 and 250000 baud were set and read back. A pseudo-terminal has no real speed, so this shows that the
  kernel takes the setting, not that an adapter keeps it. It needs `ffi` in the package that does it. The trial below still
  uses `stty`, which refuses 76800.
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
- **The station runs in a thread of its own**, as `mstp_thread.blood` does: the thread owns the port and the station,
  two bounded queues and a waker join it to the `Wire` layer, atomics count what it does. Still to decide or to add:
  - the program's grant of `.Scheduler` for the thread;
  - an open that fails should fail when the layer starts; in the trial the first `receive` reports it;
  - what is still queued when the layer ends is discarded; the real layer should send it first, within a time limit;
  - the end of the layer waits for the thread, so it hangs if the thread hangs in `open` (a port without `clocal`
    waits for a carrier) or in `write_all` (a pseudo-terminal whose other end stops reading). Neither was tried.
- **The package `serial` opens and sets the port**, in Blood, without `stty` and without C code. `bacnet_mstp` uses it, and
  other libraries can. It has `ffi` with the symbol `ioctl`, so whoever adds `bacnet_mstp` allows that; `bacnet` itself stays
  without `ffi`. The station gets the speed too: it needs it for T_turnaround and for the time its own frames take
  (the wait for a reply starts after the last octet has left).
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

With the thread: `mstp_trial pause /dev/pts/N 6 5` against the simulator, and `mstp_trial hold b 5 12 compute` (or
`sleep`, `allocate`, `receive`) as the station that `ask` polls.
