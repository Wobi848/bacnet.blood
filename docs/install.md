# Add it to a program

Part of the [README](../README.md).

```sh
blood pkg add github:Wobi848/bacnet.blood@v0.7.0 --name bacnet --caps Net,Clock
```

`--name bacnet` is needed: `blood pkg add` names the dependency after the repository, and the package is
called `bacnet` (its `package.blood` says so); there are no aliases. In `package.blood`, the package needs the
capabilities of the UDP layer, and nothing else; there is no `ffi`:

```text
Dep { name: "bacnet", source: .Git { url: "https://github.com/Wobi848/bacnet.blood.git", tag: "v0.7.0" }, caps: [.Net, .Clock] }
```

`blood pkg add` prints the line to use. Code that only encodes and decodes needs no capability at all.

The `github:` line was tried with `v0.1.0` in an empty folder: `blood pkg add`, `blood check` and `blood build` of
the program in the README work. The package is found at the repository root. With a local clone the capabilities
were also seen to be enforced: an app whose own `caps` lack `.Clock` is refused with "cannot grant 'bacnet'
capability .Clock: exceeds own caps ceiling".
The dependant needs `.Net` and `.Clock`; `std.sys.Poll` is not a capability. The compiler pin (`toolchain: "0.0.28"`)
is in this repository's `workspace.blood`, which only applies when you work in this repository: a dependant
chooses its own compiler, and nothing makes it use 0.0.28. The released versions up to 0.7.0 were tried with
0.0.26, the repository is now checked with 0.0.28; on another version the library may not compile. The workspace's example `bacnet_reader` is not built by the dependant; whether it
is fetched along with the dependency was not looked at.
