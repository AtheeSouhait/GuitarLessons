# Guitar Lessons peer protocol, version 1

This specification describes how to implement a compatible peer. It needs no Guitar Lessons account or API key. See `score.js` for the reference encoding and `test.js` for a loopback example.

## Discovery and transport

Use Hyperswarm with a fresh transport key each time the app joins. Use HyperDHT's public bootstrap nodes or supply compatible nodes. The transport uses encrypted Noise streams. A peer is a participating computer. Each topic is the 32 raw bytes of SHA-256 over the exact UTF-8 string below.

| Topic | String | Participants |
| --- | --- | --- |
| Catalogue | `guitar-lessons/v1/catalog` | Participants look up and announce |
| Recording | `guitar-lessons/v1/youtube/VIDEO_ID` | Holders announce. Searchers look up. |

Replace VIDEO_ID with the eleven case-sensitive characters of the YouTube video ID. Ignore playlist, time, host and tracking parameters. A recording can have many editions. This protocol does not merge different uploads. The app restarts discovery with a new transport identity after wake.

## Messages

Each direction carries UTF-8 JSON objects terminated by LF, each under 1,500,000 bytes. Send the current public catalogue upon connection. Send changes as they occur. Peers can close a connection on malformed data, invalid signatures or excessive traffic.

| Object | Meaning |
| --- | --- |
| `{"reset":1}` | Clear this connection's previous offers. |
| `{"offers":[HEAD]}` | Up to 32 verified headers. Index by edition ID. |
| `{"removed":[ID]}` | Stop advertising these editions from this peer. |
| `{"find":TOPIC_HEX}` | Request offers for the specified recording topic, encoded as lower-case hex. |
| `{"get":ID}` | Request a complete edition by its ID. |
| `{"head":HEAD,"body":BASE64}` | Reply only to a request. The body is the compressed score. |

A connection can advertise 2,048 entries in its initial catalogue. Search a video topic for specific matches outside the sample. A missing reply can mean the copy disappeared. Try another holder after 15 seconds. Drop a disconnected peer's offers. Do not count offers as proof of storage.

## Signed editions

Generate a local Ed25519 author key pair on first publication. This key stays separate from the temporary transport key. Only the public part goes on the network. A signature identifies the signing key. It cannot establish a person's identity, ownership or transcription accuracy.

Use compact ECMAScript JSON.stringify encoding, UTF-8 and the field order below. Optional absent fields are omitted. Numbers must be finite. No metadata goes in gzip headers. Use gzip with the v1 reference encoder (pako 2.1.0, level 6, OS byte 19). The reference implementation checks for a byte-identical re-encoding, so use the same compression implementation for interoperability. Limit the uncompressed score to 4 MiB and the compressed score to 1 MiB.

* Score fields in order are `duration, tuning, capo, events, sections, tips, sync, delay`. Tuning runs high to low. Each sync pair maps score time to recording time. Times and delay use seconds.
* Event fields are `time, duration, bar, chord, notes, attack?, evidence?`. A note has `string, fret, tech, finger?, pick?`. String numbers start at one. Frets are relative to the capo. A section has `time, name`. A tip has `time, headline, body, chord`.
* Header metadata in order is `v, video, title, artist, author, level, technique, duration, size, digest, key`. Use integer version 1. Level is Beginner, Intermediate or Advanced. Size is the compressed byte count. Digest is the lower-case SHA-256 hex of those bytes. Key is the unpadded base64url encoding of the 32-byte author public key.
* Prefix the encoded metadata with the UTF-8 bytes of `guitar-lessons/v1` and one LF. Compute the edition ID as lower-case SHA-256 hex of the resulting bytes. Sign those same bytes with Ed25519. Append `id` and standard base64 `signature` to the header. Use standard base64 for the compressed body.
* Verify the signature, edition ID, body hash, size, schema, duration, tuning, notes, timings and sync points before storage or playback. Never execute lesson data. Never accept peer-supplied media paths, local IDs, credentials or file names.

## Compatibility example

Use the signed First Light test packet in `Website/assets/edition.json` for offline tests. Its synthetic video identifier `test_Vid-01` is only a fixture. Do not look up or announce it. The test key has no publishing authority.

* Edition ID is `cc445b490ac8f60e07ea827ced37e3e48e3cc0bae7ec97506cc38f6a17fe9baa`.
* Compressed body digest is `5cb495583918f609d74dc37aa8594b3fcc754cb3c4068c98dd98f51f902dc7d9`.
* Uncompressed size is 11032 bytes. Compressed size is 1120 bytes.
* Recording topic in hex is `dcc1953a55e07c920f70d957291c191788091f34e880d9634509ccba6c67a112`.

Decode the packet, verify its signature and compare its score to the portable First Light example by field value. Do not compare the JSON key order of the portable file. Only the network encoding fixes that order. Use the reference gzip encoder with a zero timestamp and no optional fields. A different compressor can produce valid gzip bytes that version 1 rejects. Test exact bytes before advertising compatibility.

## Availability and limits

Announce only explicit publications and verified volunteer copies. Keep the user's private library separate. The client favors editions with few observed holders. On a full cache, it can discard redundant copies before less available ones. Recompute supply after connection changes. The 20-holder target concerns observed connections only. It cannot guarantee network-wide availability. Publication withdrawal is local. The publishing Mac remembers withdrawn IDs to prevent automatic recaching. Other peers can retain them.

A public network can expose addresses, recording interests and associations between signed publications. A topic hash is guessable. This design provides no global moderation, guaranteed recall, anonymous browsing or always-on host. Run the tests on an isolated network with sample data. Use only lessons you have permission to distribute.
