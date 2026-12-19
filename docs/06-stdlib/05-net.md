# Networking

The `std.net` package has TCP and UDP sockets, TLS, and an HTTP/1.1 server and client, all built on
[processes](04-concurrent.md), and IP addresses as text and as bytes. A call that has to wait,
such as an accept or a read, parks only the process that makes it. Each module exports functions
and types, so a program imports it both ways:

```text
import std.net.Tcp as Tcp;
import type { Listener, Stream } from std.net.Tcp;
```

## Sockets and processes

- **A socket belongs to the process that made it**, and only that process may use it; it closes
  when that process finishes.
- **Sending moves it.** A socket sent in a message, inside an enum, or captured by a new process,
  moves to the receiver: the sender's handle then reads as closed, and the receiver owns it once
  it receives the message, or the new process from its start. A message never received closes it,
  and one that cannot be sent leaves it with the sender.
- **A socket in a global stays with its maker.** In the copy of the globals a new process starts
  with, it reads as closed, so hold sockets in locals and pass them on.
- **Failures throw Bytes** saying what went wrong, such as `Connection refused`. A call with a time
  limit returns `null` once the limit passes. Using a socket that is closed, or that belongs to
  another process, throws `socket closed, or another process's`.

## std.net.Tcp

| Function | Description |
| --- | --- |
| `listen(host: Bytes, port: I32, shared = false): Listener` | a listener on `host`, `""` for every address, and `port`, 0 for any free one |
| `connect(host: Bytes, port: I32): Stream` | a stream connected to `host` and `port` |
| `connectWithin(host: Bytes, port: I32, ms: I32): ?Stream` | the same, or `null` once `ms` pass without connecting |
| `connectFrom(localHost: Bytes, localPort: I32, host: Bytes, port: I32): Stream` | a stream connected to `host` and `port` from that local address, in `host`'s family |
| `connectFromWithin(localHost: Bytes, localPort: I32, host: Bytes, port: I32, ms: I32): ?Stream` | the same, or `null` once `ms` pass without connecting |

The local port may be one a listener made with `listen`'s `shared` argument holds, which is how a server connects from the port it listens on; a listener that is not shared makes `connectFrom` throw.

| `Listener` method | Description |
| --- | --- |
| `accept(): Stream` | the next connection, waiting as long as it takes |
| `acceptWithin(ms: I32): ?Stream` | the same, or `null` once `ms` pass with none |
| `port(): I32` | the port it listens on, the one chosen when it was asked for 0 |
| `localHost(): Bytes`, `localIp(): Bytes` | the address it listens on, as text and as the bytes [`std.net.Ip`](#stdnetip) gives |
| `close(): Bool` | stops listening; whether it was open |

| `Stream` method | Description |
| --- | --- |
| `read(max: I32): Bytes` | up to `max` bytes, as soon as there are any; empty once the other end has closed |
| `readWithin(max: I32, ms: I32): ?Bytes` | the same, or `null` once `ms` pass with nothing to read |
| `readOr<M>(inbox: Inbox<M>, max: I32): Event<M>` | as `read`, or the next message, whichever comes first |
| `readOrWithin<M>(inbox: Inbox<M>, max: I32, ms: I32): ?Event<M>` | the same, or `null` once `ms` pass with neither |
| `write(data: Bytes)` | writes all of `data`, waiting while the other end is slow to take it |
| `close(): Bool` | closes it; whether it was open |
| `peerHost(): Bytes`, `peerIp(): Bytes`, `peerPort(): I32` | the address of the other end, as text and as bytes, and its port |
| `localPort(): I32` | the port of its own end |
| `localHost(): Bytes`, `localIp(): Bytes` | the address of its own end, as text and as bytes |

A read gives what has arrived, which may be less than the other end wrote at once, so a reader
loops until it has what it needs.

```jello
// expect: hello world|true|Connection refused
import std.concurrent.Process as Process;
import type { Process, Inbox } from std.concurrent.Process;
import std.net.Tcp as Tcp;
import type { Listener, Stream } from std.net.Tcp;

// Echoes what S reads until its other end closes.
let echo = fn(s: Stream) {
  let data = s.read(1024);
  while (data.len() > 0) { s.write(data); data = s.read(1024); }
  s.close();
};

let run = fn(): Bytes {
  let listener = Tcp.listen("127.0.0.1", 0);
  let port = listener.port();
  Process.spawn<I32>(fn(_: Inbox<I32>) {
    while (true) {
      let s = listener.accept();
      Process.spawn<I32>(fn(_: Inbox<I32>) { echo(s); });
    }
  });

  let client = Tcp.connect("127.0.0.1", port);
  client.write("hello ");
  client.write("world");
  let got = "";
  while (got.len() < 11) { got = got + client.read(64); }
  let quiet = client.readWithin(64, 20) == null;
  client.close();

  let closed = Tcp.listen("127.0.0.1", 0);
  let closedPort = closed.port();
  closed.close();
  let refused = try { Tcp.connect("127.0.0.1", closedPort); "" } catch (e) { e as Bytes };
  got + "|" + Std.string(quiet) + "|" + refused
};
run()
```

### Waiting for data or a message

A process that serves a connection may also have to answer its inbox: a request from another
process, or a tick it sent itself. `readOr` waits for both and gives whichever comes first, as an
`Event<M>`:

```text
export enum Event<M> { Data(bytes: Bytes); Message(value: M); }
```

Data already waiting is read before a message already waiting, and an empty `Data` still means the
other end has closed. A process parked in `readOr` can be stopped like one parked anywhere else.

```jello
// expect: data:hello message:tick data:
import std.concurrent.Process as Process;
import type { Inbox } from std.concurrent.Process;
import std.net.Tcp as Tcp;
import type { Stream, Event } from std.net.Tcp;

let run = fn(): Bytes {
  let listener = Tcp.listen("127.0.0.1", 0);
  let client = Tcp.connect("127.0.0.1", listener.port());
  let server = listener.accept();
  let inbox = new Inbox<Bytes>();
  client.write("hello");
  inbox.sendAfter(20, "tick");
  let seen: Array<Bytes> = [];
  let open = true;
  while (open) {
    match (server.readOr(inbox, 64)) {
      Data(bytes) => {
        seen.push("data:" + bytes);
        open = bytes.len() > 0;
      },
      Message(value) => {
        seen.push("message:" + value);
        client.close();
      },
    };
  }
  seen.join(" ")
};
run()
```

## std.net.Udp

| Function | Description |
| --- | --- |
| `bind(host: Bytes, port: I32, shared = false): Socket` | a socket bound to `host`, `""` for every address, and `port`, 0 for any free one |
| `connect(host: Bytes, port: I32, localHost = "", localPort = 0, shared = false): Socket` | a UDP socket bound locally, then connected to one peer |
| `hostOf(address: Address): Bytes`, `ipOf(address: Address): Bytes` | the host of `address`, as text and as the bytes [`std.net.Ip`](#stdnetip) gives |
| `portOf(address: Address): I32` | the port of `address` |
| `addressOf(ip: Bytes, port: I32): Address` | the address of an IP's 4 or 16 bytes, as [`std.net.Ip`](#stdnetip) gives them, and a port; equal to a datagram's from them; throws for anything else |

| `Socket` method | Description |
| --- | --- |
| `sendTo(data: Bytes, to: Address)` | sends `data` as one datagram to a received address without resolving it |
| `sendToHost(data: Bytes, host: Bytes, port: I32)` | resolves `host` and sends `data` as one datagram |
| `sender(): Sender` | a send-only copy of it, owned by the caller and movable to another process; throws for a secured or closed socket |
| `send(data: Bytes)` | sends `data` to a connected socket's peer as one datagram, which may be empty |
| `receive(max: I32): Datagram` | the next datagram, up to `max` bytes of it, waiting as long as it takes |
| `receiveWithin(max: I32, ms: I32): ?Datagram` | the same, or `null` once `ms` pass with none |
| `receiveMany(max: I32, count: I32): Array<Datagram>` | the datagrams already waiting, up to `count` of them (64 at most) and `max` bytes of each, without waiting; fewer than that only when no more were waiting |
| `receiveOr<M>(inbox: Inbox<M>, max: I32): Event<M>` | as `receive`, or the next message, whichever comes first |
| `receiveOrWithin<M>(inbox: Inbox<M>, max: I32, ms: I32): ?Event<M>` | the same, or `null` once `ms` pass with neither |
| `port(): I32` | the port it is bound to, the one chosen when it was asked for 0 |
| `localHost(): Bytes`, `localIp(): Bytes` | the address it is bound to, as text and as bytes |
| `peerHost(): Bytes` | the numeric host of its connected peer, or of the last datagram's sender; `""` before either |
| `peerIp(): Bytes` | the same host as bytes; empty before either |
| `peerPort(): I32` | the port of that peer; -1 before there is one |
| `close(): Bool` | closes it; whether it was open |
| `dontFragment(on: Bool): Bool` | sets or clears the don't-fragment bit on datagrams sent; `false` where the platform cannot |
| `hopLimit(n: I32): Bool` | sets the IPv4 TTL or IPv6 hop limit, 1 to 255, of datagrams sent; `false` if it cannot |
| `reportUnreachable(on: Bool): Bool` | lets ICMP errors for datagrams sent reach it, or stops them; `false` but on Linux |
| `unreachable(): ?Unreachable` | the oldest ICMP error waiting, or `null` |
| `trafficClass(n: I32): Bool` | sets the IPv4 TOS or IPv6 traffic class, 0 to 255, of datagrams sent; `false` if it cannot |
| `reportHeaders(on: Bool): Bool` | has each datagram received carry its TTL or hop limit and TOS or traffic class, or stops that; `false` on Windows or for a secured socket |

| `Sender` method | Description |
| --- | --- |
| `sendTo(data: Bytes, to: Address)`, `sendToHost(data: Bytes, host: Bytes, port: I32)` | as the socket's, from the socket's address and port |
| `close(): Bool` | closes it; whether it was open |

A `Sender` shares its socket's address and port but receives nothing. Only a socket's owner may use
it, so a process that must answer peers another process reads gives the reader's socket's
`sender()` to the answering one. Closing the socket leaves its senders open, and closing a sender
leaves the socket open. Close a `Sender` once done: one dropped unclosed keeps a poller registration
until its socket closes.

A `Datagram` has `data: Bytes` and `address: Address`, the socket address of its sender, and `ttl: I32`
and `tos: I32`, the TTL or hop limit and the TOS or traffic class it arrived with once the socket asked
with `reportHeaders(true)`, else `-1` for both.
`Address` is a record, `{ raw: Bytes }`, holding that address as the system gives it; `==`
compares it structurally, so it may be a `HashMap` key, as for sessions per peer. `hostOf`, `ipOf` and
`portOf` decode it only when asked. `addressOf` builds one from an IP's bytes and a port, so that a
relay sending to the same peer again and again builds its address once and sends with `sendTo`.
It equals the address of a datagram from that IP and port, except a scoped (link-local) IPv6 one.
A socket bound to every address may see an IPv4 sender as IPv6, `::ffff:a.b.c.d`; build its
address from those 16 bytes, which `ipOf` gives. `receiveOr` waits as `readOr` does, giving an
`Event<M> { Datagram(value: Datagram); Unreachable(value: Unreachable); Message(value: M); }`.

`receiveMany` serves a process that reads a busy socket once it is ready, as from a `Poll` set:
Linux takes the whole batch with one system call (`recvmmsg`), and other systems loop. Because it
says when the socket ran dry, a reader stops there rather than make one more call to find out. An
error met after some datagrams were taken is thrown by the next receive. A secured socket throws.

A peer that is gone may answer a datagram with an ICMP error. Only Linux reports these to an
unconnected socket, and only once it asks with `reportUnreachable(true)`; elsewhere that call
returns `false`, as it does for a connected or secured socket. Then `receiveOr` gives the oldest
as `Unreachable`, holding the `address` the datagram was sent to and the ICMP `kind` (its type)
and `code` and, for a "fragmentation needed" error, the path's MTU as `data` (else `0`), and `Wait.any` gives it as `Ready.Unreachable`; `receive`, `receiveWithin` and `receiveMany` drop
them, and sends to other peers are unaffected.

An IPv6 host, such as `"::"`, takes IPv6 only, so `"0.0.0.0"` and `"::"` may share a port: the
portable way to serve both families, for `Tcp.listen` too. `""` always takes IPv4.

Passing `shared: true` asks the platform for `SO_REUSEPORT`; the default remains exclusive. Linux
distributes UDP traffic among shared sockets, while BSD and macOS do not promise that distribution.
On Windows shared binding is unsupported and throws.

A connected UDP socket accepts datagrams only from its peer. It can share a listener's local
address when both are bound with `shared: true`, which gives each peer its own process-owned socket.

```jello
// expect: ping 127.0.0.1 true|pong ping|true
import std.net.Udp as Udp;
import type { Socket, Datagram } from std.net.Udp;

let run = fn(): Bytes {
  let a = Udp.bind("127.0.0.1", 0);
  let b = Udp.bind("127.0.0.1", 0);
  a.sendToHost("ping", "127.0.0.1", b.port());
  let d = b.receive(64);
  let fromA = Udp.portOf(d.address) == a.port();
  b.sendTo("pong " + d.data, d.address);
  let answer = a.receive(64).data;
  let none = a.receiveWithin(64, 20) == null;
  a.close();
  b.close();
  d.data + " " + Udp.hostOf(d.address) + " " + Std.string(fromA) + "|" + answer + "|"
    + Std.string(none)
};
run()
```

## std.net.Tls

TLS 1.2 on TCP streams, with the vendored Mbed TLS 3.5.1, in the native library `tls.jdll`: a
program importing this module needs it, and no other loads it. A configuration is one side's: a
server's certificate chain and private key, or the certificates a client trusts. Securing a stream
runs the handshake on it, and from then on its `read`, `write` and `close` carry encrypted data;
closing it tells the other end first. A client checks the server's certificate against those it
trusts and against the name it connected to. A configuration sent to another process is shared;
a secured stream moves as any stream does.

| Function | Description |
| --- | --- |
| `library(): Bytes` | the TLS library's name and version, `"Mbed TLS 3.5.1"` |
| `server(certificates: Bytes, key: Bytes): Config` | a server's configuration: a PEM certificate chain, the server's own first, and that certificate's PEM private key |
| `client(trusted: Bytes): Config` | a client's configuration, trusting the PEM certificates `trusted`, or the system's when it is `""` |
| `accept(listener: Listener, config: Config): Stream` | the listener's next connection, secured as `config`'s server |
| `connect(host: Bytes, port: I32, config: Config): Stream` | a stream connected to `host` and `port`, secured as `config`'s client of `host` |
| `secureServer(stream: Stream, config: Config): Stream` | secures a connected stream as `config`'s server, and returns it |
| `secureClient(stream: Stream, config: Config, host: Bytes): Stream` | secures a connected stream as `config`'s client of the server `host`, the name its certificate must have, which may not be empty, and returns it |
| `secureServerWithin(stream: Stream, config: Config, ms: I32): ?Stream` | the same, or `null` once `ms` pass without a handshake |
| `secureClientWithin(stream: Stream, config: Config, host: Bytes, ms: I32): ?Stream` | the same, or `null` once `ms` pass without a handshake |

PEM that cannot be read, or a key that is not the certificate's, throws what is wrong, as Bytes.
So does a handshake that fails, such as for a certificate the client does not trust, and the
stream is then closed. A timed handshake that returns `null` also closes its stream. The system's
certificates are those in the file `SSL_CERT_FILE` names and the `:`-separated directories
`SSL_CERT_DIR` names, as OpenSSL reads them. When neither is set, they are the first of `/etc/ssl/cert.pem`, `/etc/ssl/certs/ca-certificates.crt`,
`/etc/pki/tls/certs/ca-bundle.crt` and `/etc/ssl/ca-bundle.pem` there is.

```text
let server = Tls.server(File.readText("cert.pem"), File.readText("key.pem"));
let listener = Tcp.listen("", 8443);
let stream = Tls.accept(listener, server);

let api = Tls.connect("example.com", 443, Tls.client(""));
```

```jello
// expect: Mbed TLS 3.5.1: X509 - The CRT/CRL/CSR format is invalid, e.g. different type expected
import std.net.Tls as Tls;
import type { Config } from std.net.Tls;

let _system = Tls.client("");
let bad = "";
try { Tls.client("no certificate here"); } catch (e) { bad = e as Bytes; }
Tls.library() + ": " + bad
```

## std.net.Dtls

DTLS uses the same certificates as TLS, over a UDP socket connected to one peer. A `send` is one
encrypted record, which must not be empty, and a `receive` is one decrypted record; an empty one
means the peer closed. A handshake resends its flight when no answer comes, and the `Within`
forms return `null` once their time passes. A server's listener is a UDP socket bound `shared`:
`accept` answers each ClientHello with a cookie, keeping nothing for it, and opens a socket only
for a client that returns a valid one. That socket shares the listener's address, is connected to
the client, and finishes its handshake on its first `send` or `receive`, or sooner through
`handshakeWithin`, which lets a server give up on a client that returned a cookie and then
stalled. Mbed TLS takes a ClientHello only whole, in one record, as a client that knows its
path's MTU sends it; one split across records fails its handshake.

**Windows:** a DTLS server cannot run on Windows. Its listener has to be bound `shared`, and
shared binding throws there, so neither `accept` nor `acceptWithin` can be reached. DTLS clients,
`connect` and `connectWithin`, work on every platform.

| Function | Description |
| --- | --- |
| `server(certificates: Bytes, key: Bytes): Config` | a DTLS server configuration |
| `client(trusted: Bytes): Config` | a DTLS client configuration, trusting the system's certificates when `trusted` is empty |
| `connect(host: Bytes, port: I32, config: Config): Udp.Socket` | connects and handshakes with one peer |
| `connectWithin(host: Bytes, port: I32, config: Config, ms: I32): ?Udp.Socket` | the same, or `null`, with its socket closed, when the handshake times out |
| `accept(listener: Udp.Socket, config: Config): Udp.Socket` | the next client to return a valid cookie, on a socket of its own; not on Windows |
| `acceptWithin(listener: Udp.Socket, config: Config, ms: I32): ?Udp.Socket` | the same, or `null` when none comes in time; not on Windows |
| `handshakeWithin(socket: Udp.Socket, ms: I32): Bool` | finishes the socket's handshake: `true` once done, at once if it was, or `false`, with the socket closed, once `ms` pass |

## std.net.Wait

`readOr` and `receiveOr` wait on one socket and the inbox. A process that owns several sockets,
such as a relay with a socket on each side, waits on all of them at once with `Wait.any`:

```text
export enum Ready<M> { Socket(index: I32); Unreachable(value: Udp.Unreachable); Message(value: M); Timeout; }
```

`Socket(index)` names the first source, in the array's order, that a read would find something
on: data, the other end closing, or an error. The others are left as they are, for the next wait.
A socket is ready only when it is ready now, never because of data already read. A TLS or DTLS
source is also ready when its session holds data from a record already received; a secured
socket can also be ready with only part of a record, and its read then waits for the rest.
A UDP socket that asked for ICMP errors gives the oldest waiting as `Unreachable` rather than
`Socket`. `Message` comes only when no socket is ready, and `Timeout` once `ms` pass, if `ms` is not -1.
The sources must belong to the waiting process, and none may appear twice.

| Function | Description |
| --- | --- |
| `udp(socket: Udp.Socket): Source` | a UDP or DTLS socket to wait on |
| `stream(stream: Tcp.Stream): Source` | a TCP or TLS stream to wait on |
| `listener(listener: Tcp.Listener): Source` | a listener, ready when a connection is waiting |
| `any<M>(sources: Array<Source>, inbox: Inbox<M>, ms: I32 = -1): Ready<M>` | waits for the first ready source, a message, or `ms` |

```jello
// expect: 1:two 0:one
import type { Inbox } from std.concurrent.Process;
import std.net.Udp as Udp;
import std.net.Wait as Wait;

let run = fn(): Bytes {
  let sockets = [Udp.bind("127.0.0.1", 0), Udp.bind("127.0.0.1", 0)];
  let inbox = new Inbox<Bytes>();
  sockets[1].sendToHost("two", "127.0.0.1", sockets[1].port());
  let seen: Array<Bytes> = [];
  for (_ in [1, 2]) {
    match (Wait.any<Bytes>([Wait.udp(sockets[0]), Wait.udp(sockets[1])], inbox, 1000)) {
      Socket(i) => {
        seen.push(Std.string(i) + ":" + sockets[i].receive(64).data);
        sockets[0].sendToHost("one", "127.0.0.1", sockets[0].port());
      },
      _ => seen.push("none"),
    };
  }
  seen.join(" ")
};
run()
```

## std.net.Poll

`Wait.any` looks at every source on every call, which suits a few sockets. A process that waits
on many, such as a relay serving thousands of peers, keeps them in a `Poll` instead: a socket
joins once, and a wait costs the same however many have joined.

```text
import type { Poll, Ready } from std.net.Poll;
export enum Ready<M> { Socket(key: I32); Message(value: M); Timeout; }
```

Each socket joins under a key of the caller's choosing, 0 or more, such as its index in an
array, and waits report it by that key. A wait reports a socket once each time it becomes
readable: with data, the other end closing, or an error. A socket reported and left unread is not
reported again until more arrives, so whoever handles the report reads until a read finds
nothing. A report can also come for data already read, and the read then finds nothing. A socket
leaves the set when it is taken out, closed, secured or sent to another process. `Message` comes
only when no socket is ready, and `Timeout` once `ms` pass, if `ms` is not -1. A UDP socket that
asked for ICMP errors takes them with `unreachable` or `receiveOr`.

A set belongs to the process that made it, and any other process using it fails. Its sockets must
belong to that process too, be plain rather than secured, and be in no other set.

| Method | Description |
| --- | --- |
| `new Poll()` | an empty set, belonging to the caller |
| `add(source: Wait.Source, key: I32)` | adds a socket, reported by `key` |
| `remove(source: Wait.Source): Bool` | takes a socket out; whether it was in |
| `wait<M>(inbox: Inbox<M>, ms: I32 = -1): Ready<M>` | the key of a readable socket, a message, or `Timeout` once `ms` pass |

```jello
// expect: two one
import type { Inbox } from std.concurrent.Process;
import std.net.Udp as Udp;
import type { Datagram } from std.net.Udp;
import std.net.Wait as Wait;
import type { Poll } from std.net.Poll;

let run = fn(): Bytes {
  let sockets = [Udp.bind("127.0.0.1", 0), Udp.bind("127.0.0.1", 0)];
  let poll = new Poll();
  poll.add(Wait.udp(sockets[0]), 0);
  poll.add(Wait.udp(sockets[1]), 1);
  let inbox = new Inbox<Bytes>();
  sockets[1].sendToHost("two", "127.0.0.1", sockets[1].port());
  let seen: Array<Bytes> = [];
  for (_ in [1, 2]) {
    match (poll.wait<Bytes>(inbox, 1000)) {
      Socket(key) => {
        // Read until a read finds nothing.
        let datagram = sockets[key].receiveWithin(64, 0);
        while (datagram != null) {
          seen.push((datagram as Datagram).data);
          datagram = sockets[key].receiveWithin(64, 0);
        }
        sockets[0].sendToHost("one", "127.0.0.1", sockets[0].port());
      },
      _ => seen.push("none"),
    };
  }
  seen.join(" ")
};
run()
```

## std.net.Http

An HTTP/1.1 server, which runs a process for each connection and keeps it open for request after
request, and a client. It speaks plain HTTP only. Bodies are read whole, sized by `Content-Length`
or sent chunked, up to 16 MiB; the server answers a larger one with 413 and always answers with a
`Content-Length`. Header names compare without regard to ASCII case.

```text
import std.net.Http as Http;
import type { Request, Response, Header, Client } from std.net.Http;
```

### Serving

| Function | Description |
| --- | --- |
| `serve(listener: Listener, handle: (Request) -> Response)` | answers every connection `listener` accepts, each in a process of its own, with `handle` |

`serve` runs until accepting fails, as it does once the listener closes, and then throws why. A
request that `handle` throws for gets a 500. The server answers 400 to what is not HTTP/1.x and
closes the connection after a request that asks it to, or an HTTP/1.0 request without
`keep-alive`.

| Type | Fields and methods |
| --- | --- |
| `Request` | `verb: Bytes`, such as `"GET"`; `target: Bytes`, such as `"/index.html?q=1"`; `version: Bytes`; `headers: Array<Header>`; `body: Bytes`; `header(name: Bytes): ?Bytes`, the first header called `name`; `path(): Bytes`, the target up to any query |
| `Response` | `new Response(status: I32, body: Bytes)`; `status: I32`; `headers: Array<Header>`; `body: Bytes`; `withHeader(name: Bytes, value: Bytes): Response`, which adds a header and returns the response; `header(name: Bytes): ?Bytes` |
| `Header` | `new Header(name: Bytes, value: Bytes)`; `name: Bytes`, as it was sent; `value: Bytes` |

### Requesting

| Function or method | Description |
| --- | --- |
| `connect(host: Bytes, port: I32): Client` | a client connected to `host` and `port` |
| `Client.get(target: Bytes): Response` | sends a `GET` of `target` and reads the response |
| `Client.send(verb: Bytes, target: Bytes, headers: Array<Header>, body: Bytes): Response` | sends any request and reads the response |
| `Client.close()` | closes the connection |

A client sends its requests one after another on one connection, adding a `Host` header unless
the request has one. It throws when the server closes the connection before answering.

```jello
// expect: 200 hello /greet?name=jello text/plain|200 got 5 bytes|404 |500 |200 hello /again
import std.concurrent.Process as Process;
import type { Process, Inbox } from std.concurrent.Process;
import std.net.Tcp as Tcp;
import type { Listener, Stream } from std.net.Tcp;
import std.net.Http as Http;
import type { Request, Response, Header, Client } from std.net.Http;

let handle = fn(req: Request): Response {
  if (req.path() == "/missing") { return new Response(404, ""); };
  if (req.path() == "/boom") { throw "boom"; };
  if (req.verb == "POST") {
    return new Response(200, "got " + Std.string(req.body.len()) + " bytes");
  };
  new Response(200, "hello " + req.target).withHeader("Content-Type", "text/plain")
};

// RES's status and body.
let show = fn(res: Response): Bytes { Std.string(res.status) + " " + res.body };

let run = fn(): Bytes {
  let listener = Tcp.listen("127.0.0.1", 0);
  let port = listener.port();
  Process.spawn<I32>(fn(_: Inbox<I32>) { Http.serve(listener, handle); });

  let client = Http.connect("127.0.0.1", port);
  let first = client.get("/greet?name=jello");
  let kind = match (first.header("content-type")) { null => "none", value => value };
  let out = [show(first) + " " + kind];
  out.push(show(client.send("POST", "/upload", [new Header("X-Note", "demo")], "12345")));
  out.push(show(client.get("/missing")));
  out.push(show(client.get("/boom")));
  out.push(show(client.get("/again")));
  client.close();
  out.join("|")
};
run()
```

## std.net.Ip

An IP address travels in a packet as bytes: four for IPv4 and sixteen for IPv6, in network order.
`std.net.Ip` turns text into those bytes and back; sockets give their addresses as these bytes
through `localIp`, `peerIp` and `Udp.ipOf`. Parsing takes numeric addresses only, never
host names. It gives `null` for anything else, including an IPv4 part with a leading zero, which
some parsers read as octal. An IPv6 zone such as `%en0` is dropped, and a trailing dotted IPv4
address fills the last two groups. Formatting gives IPv6 text as RFC 5952 sets out: lowercase
groups without leading zeros, the first of the longest runs of two or more zero groups as `::`,
and an IPv4-mapped address as `::ffff:` and its dotted form. Bytes of the wrong length throw.

| Function | Description |
| --- | --- |
| `parseV4(text: Bytes): ?Bytes` | the four bytes of a dotted IPv4 address, or `null` |
| `parseV6(text: Bytes): ?Bytes` | the sixteen bytes of an IPv6 address, or `null` |
| `parse(text: Bytes): ?Bytes` | the bytes of an address of either family, or `null` |
| `formatV4(ip: Bytes): Bytes` | the dotted text of four bytes |
| `formatV6(ip: Bytes): Bytes` | the RFC 5952 text of sixteen bytes |
| `format(ip: Bytes): Bytes` | the text of four bytes or sixteen |

```jello
// expect: c0000201 2001:db8::1 ::ffff:192.0.2.1 true
import std.net.Ip as Ip;

let v4 = Ip.parse("192.0.2.1") ?? "";
let v6 = Ip.parse("2001:0DB8:0:0:0:0:0:1") ?? "";
let mapped = Ip.formatV6(Bytes.fromHex("00000000000000000000ffff") + v4);
`${Bytes.toHex(v4)} ${Ip.format(v6)} ${mapped} ${Ip.parse("01.2.3.4") == null}`
```
