# Original Cotomi system save: read and isolated import

The ordinary project JSON writer refuses to replace a recognized Cotomi
context, including its backup and temporary files. The native reader never
writes back to the input. This is not a replacement for the Story save route.

The supplied original 1,109-byte `system.dat` has a 64-byte
`Entis` / `cotomi context file` header, a 1,045-byte section body, and an
`object` section beginning at offset 81. Its decoded ERISA-N body consumes
exactly 23,064 bytes and contains 2,307 values in a `SystemObject` graph,
including 60 bookmarks. The implemented object subset accepts object,
array, signed 32-bit integer, and UTF-16 string. Unknown types, incomplete
input, malformed UTF-16 and out-of-bounds counts are rejected. The decoder's
two distinct initial fills check that every declared output byte is written;
they do not authenticate the source or establish a trailing checksum.
The independent NOA checksum remains unchanged.

With the Linux codec rebuilt, verify your own fixture out of tree:

    godot --headless --path godot_port --script res://tests/native_save_context_smoke.gd -- /private/system.dat

To convert the verified subset, use a new destination directory under an
existing parent. The CLI refuses any pre-existing destination, writes the
project-format system file, and checks all values on reopen:

    godot --headless --path godot_port --script res://tools/import_native_system_save.gd -- /private/system.dat /private/new-output

The supplied archive contained no original Story slot or quicksave. Native
Story resume, general object types, slot thumbnails, and exporting a file
the original engine can reopen have not been verified. Before enabling Story
interop, capture a fresh known-position slot from the original engine, check
original-to-port continuation and equivalent state, then verify the reverse
direction separately. Keep legacy project slots readable and do not rewrite
existing files in place.

## Story slot write protection

A subsequently supplied native Story slot established that the context may
begin after a complete BMP thumbnail, rather than at byte zero. The write
guard checks the declared BMP file size as the context offset, bounds that
offset against the pixel and file boundaries, and reads only the signature
there. It protects the primary, backup and both temporary save components,
even if the identified Cotomi body is not parseable. It does not scan for
signatures at arbitrary offsets.

This guard is not a Story importer or exporter. A read-only probe separately
confirmed that the sampled ScenarioObject can be structurally decoded when
finite little-endian double-precision fields are allowed. That probe does not
change production load behavior and proves neither a resumed scene nor
native writable interoperability.
