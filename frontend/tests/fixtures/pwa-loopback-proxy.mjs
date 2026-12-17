import { readFileSync } from "node:fs";
import { request } from "node:http";
import { createServer } from "node:https";
import { connect } from "node:net";

// Test-only origin. Next and the disposable Django API must also bind to loopback.
const host = "localhost:19110";
const frontendPort = 19111;
const backendPort = 19112;
const cert = process.env.STOCKFLOW_PWA_TEST_CERT;
const key = process.env.STOCKFLOW_PWA_TEST_KEY;
if (!cert || !key) throw new Error("Configure the isolated localhost test certificate and key.");

function headersFor(request) {
  const headers = { ...request.headers };
  delete headers.forwarded;
  for (const name of Object.keys(headers)) {
    if (name.startsWith("x-forwarded-")) delete headers[name];
  }
  return { ...headers, host, "x-forwarded-host": host, "x-forwarded-proto": "https" };
}

const proxy = createServer({ cert: readFileSync(cert), key: readFileSync(key) }, (incoming, outgoing) => {
  if (incoming.headers.host !== host || !incoming.url?.startsWith("/") || incoming.url.startsWith("//")) {
    outgoing.writeHead(400).end();
    return;
  }
  const path = new URL(incoming.url, `https://${host}`).pathname;
  const port = /^(?:\/api|\/media)(?:\/|$)/.test(path) ? backendPort : frontendPort;
  const upstream = request({ hostname: "127.0.0.1", port, method: incoming.method,
    path: incoming.url, headers: headersFor(incoming) }, (response) => {
    outgoing.writeHead(response.statusCode ?? 502, response.headers);
    response.pipe(outgoing);
  });
  upstream.on("error", () => {
    if (outgoing.headersSent) outgoing.destroy();
    else outgoing.writeHead(502).end();
  });
  outgoing.on("close", () => upstream.destroy());
  incoming.pipe(upstream);
});

proxy.on("upgrade", (incoming, socket, head) => {
  if (incoming.headers.host !== host || !/^\/ws\/v1\/sync\/(?:\?|$)/.test(incoming.url ?? "")) {
    socket.end("HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n");
    return;
  }
  const upstream = connect(backendPort, "127.0.0.1", () => {
    const lines = Object.entries(headersFor(incoming)).map(([name, value]) => `${name}: ${value}`);
    upstream.write([`GET ${incoming.url} HTTP/1.1`, ...lines, "", ""].join("\r\n"));
    if (head.length) upstream.write(head);
    socket.pipe(upstream).pipe(socket);
  });
  upstream.on("error", () => socket.destroy());
  socket.on("error", () => upstream.destroy());
  socket.on("close", () => upstream.destroy());
});

proxy.listen(19110, "127.0.0.1", () => console.info(`P10 isolated HTTPS origin at https://${host}`));
