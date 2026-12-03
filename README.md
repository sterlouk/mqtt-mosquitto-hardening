# MQTT broker hardening (Eclipse Mosquitto)

Step-by-step hardening of an Eclipse Mosquitto MQTT broker for a small IoT setup, with every claim backed by a
captured test: **username/password authentication**, **per-topic ACLs**, and **TLS 1.3 with a self-made CA**.
A fourth part covers the single point of failure and DDoS mitigation as an architecture write-up.

University coursework on IoT security. The full write-up, with every step and screenshot, is in
[`report/MQTT_project_report.pdf`](report/MQTT_project_report.pdf); the original brief is in
[`assignment/`](assignment/MQTT-hardening-9-1.pdf).

## The system

```mermaid
flowchart LR
    P["publisher.py<br/>(temperature sensor)"] -- "publish outside_temp" --> B(("Mosquitto broker<br/>:1883 plain<br/>:8883 TLS"))
    B -- "deliver outside_temp" --> S["subscriber.py<br/>(monitoring client)"]
```

Devices never talk to each other directly. All traffic goes through the broker, so the broker is the part worth
hardening. The publisher sends a JSON temperature reading every 5 seconds; the subscriber prints what it receives.

## What was done

| # | Goal | Mechanism | Folder |
|---|------|-----------|--------|
| 1 | Only authenticated clients may connect | `mosquitto_passwd` password file, `allow_anonymous false`, `password_file` | [`q1-authentication`](q1-authentication) |
| 2 | Clients may only use the topics they are allowed to | ACL file, one block per user, `acl_file` | [`q2-acl`](q2-acl) |
| 3 | Encrypted traffic, verified broker identity | Own CA + broker certificate (OpenSSL), TLS listener on 8883 | [`q3-tls`](q3-tls) |
| 4 | Remove the single point of failure, mitigate DDoS | Architecture write-up | [report, Query 4](report/MQTT_project_report.pdf) |

Each folder holds that stage's `publisher.py`, `subscriber.py` and `mosquitto.conf` (only the lines added to the
default template). Stage 2 adds `acl.txt`; stage 3 adds `generate_certs.cmd`.

## Results

### 1. Authentication

Anonymous clients are refused; clients with a valid login are accepted.

| Anonymous client | `user1` with password |
|---|---|
| `CONNACK (5)` "Connection Refused: not authorised" | `CONNACK (0)`, message published |

![anonymous refused](screenshots/q1_anonymous_refused.png)
![authenticated](screenshots/q1_auth_ok.png)

### 2. Topic ACLs

Two users, one topic (`outside_temp`):

| User | Role | Permission |
|---|---|---|
| `user1` | publisher | `write` only |
| `user2` | subscriber | `read` only |

Tested and observed in the broker log:

- allowed: `user1` publishes, `user2` receives;
- `user1` publishing to `other_topic` is dropped: `Denied PUBLISH`;
- `user2` publishing to `outside_temp` is dropped: `Denied PUBLISH`;
- `user1` (write-only) subscribing to `outside_temp` is accepted, but **no message is ever delivered** to it. This is
  how this Mosquitto version enforces `read` rules: the broker acknowledges the subscription and then withholds
  the messages. The log shows `Received PUBLISH` lines with no matching `Sending PUBLISH`.

![user1 denied on another topic](screenshots/q2_publish_denied_user1.png)
![read denied for the publisher user](screenshots/q2_read_denied.png)

### 3. TLS

A small CA (`MyTestCA`) signs the broker certificate (`CN=localhost`, SAN `localhost` and `127.0.0.1`). Port 8883 is
the TLS listener; the logins and ACLs from stages 1 and 2 still apply on top.

- With the CA file, a client connects and the broker logs `negotiated TLSv1.3 cipher TLS_AES_256_GCM_SHA384`.
- Without it, the client refuses the broker (`certificate verify failed`) and the broker logs
  `tlsv1 alert unknown ca`.
- The Python clients work over TLS with `client.tls_set(ca_certs=...)`.

![TLS negotiated](screenshots/q3_tls_client_ok.png)
![TLS refused without the CA](screenshots/q3_tls_negative.png)

### 4. Single point of failure and DDoS (summary)

A single broker is a single point of failure: if it stops, publishers and subscribers cannot communicate at all.

- **Availability:** several brokers behind a load balancer or floating IP, identical config and certificates on each,
  shared or bridged state. Active/passive is simpler; active/active adds capacity but needs brokers to exchange
  subscriptions and messages. Mosquitto has no native clustering (use bridges, or a clustering broker such as EMQX,
  HiveMQ or VerneMQ).
- **DDoS:** each exhaustible resource has its own defence: bandwidth (upstream scrubbing), connections
  (`max_connections`, `global_max_clients`, per-IP rate limits), CPU (terminate TLS at the load balancer),
  memory (`message_size_limit`, `max_packet_size`, `max_queued_messages`, `memory_limit`). Add private networking,
  monitoring, and redundancy.

Full discussion with tables: see the report.

## Reproduce it

Requirements: Windows, [Mosquitto 2.x](https://mosquitto.org/download/), Python 3 with `pip install paho-mqtt`
(2.x API), and OpenSSL for stage 3. Paths below follow the original setup; adjust them to yours.

**Stage 1: users and config** (Administrator console in `C:\Program Files\mosquitto`)

```
mosquitto_passwd.exe -c passwd.txt user1
mosquitto_passwd.exe passwd.txt user2
```

`-c` creates (and overwrites) the file, so use it only for the first user. Add the lines from
[`q1-authentication/mosquitto.conf`](q1-authentication/mosquitto.conf), then run the broker:

```
mosquitto.exe -c mosquitto.conf -v
```

**Stage 2:** copy [`q2-acl/acl.txt`](q2-acl/acl.txt) next to the config and use
[`q2-acl/mosquitto.conf`](q2-acl/mosquitto.conf).

**Stage 3:** run [`q3-tls/generate_certs.cmd`](q3-tls/generate_certs.cmd) to create `certs\`, point
[`q3-tls/mosquitto.conf`](q3-tls/mosquitto.conf) at those files, and restart the broker.

**Run the clients:** start the subscriber first, then the publisher, from the stage folder you are testing:

```
py subscriber.py
py publisher.py
```

Quick checks with the command-line clients:

```
mosquitto_pub.exe -h localhost -t outside_temp -m hello -d                                   # refused
mosquitto_pub.exe -h localhost -t outside_temp -m hello -u user1 -P user1_password -d        # accepted
mosquitto_pub.exe -h localhost -p 8883 --cafile certs\ca.crt -t outside_temp -m hello -u user1 -P user1_password -d
```

## Notes and limits

- **The test credentials are public.** `user1_password` and `user2_password` are throwaway values for this exercise.
  The password file and all key material are deliberately **not** in this repository (see `.gitignore`); the
  certificates are regenerated with the script.
- **The Windows service did not stay running** in my setup. `net start mosquitto` reported success but the broker
  was not listening, even though `mosquitto.exe -c mosquitto.conf --test-config` said the configuration was valid.
  I did not track down the cause; every test here used the broker started in a console, which the brief allows.
- **OpenSSL 4.1.1** was used (installed with `winget`; the brief names 3.6.1). The commands are the same.
- **Plain port 1883 is still open** in stage 3 so the earlier stages could be re-tested. In a real deployment it
  would be closed, so only the TLS listener is reachable.
- **Passwords are in the Python files** for simplicity. Real clients should read them from the environment or a
  secrets store.
- The Stage 1 Python files are a reconstruction of what was run at that stage (same code as stage 2 with a single
  user and the original topic).

## Layout

```
.
├── README.md
├── report/MQTT_project_report.pdf     full write-up: steps, code, configs, screenshots, Query 4
├── assignment/MQTT-hardening-9-1.pdf  the original brief
├── q1-authentication/                 publisher.py, subscriber.py, mosquitto.conf
├── q2-acl/                            + acl.txt
├── q3-tls/                            + generate_certs.cmd
└── screenshots/                       evidence referenced by the report
```
