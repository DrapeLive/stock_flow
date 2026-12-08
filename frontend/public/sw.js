self.addEventListener("install", () => {
  self.skipWaiting();
});

self.addEventListener("activate", (event) => {
  event.waitUntil(self.clients.claim());
});

function targetForPush(data) {
  if (data.screen === "tally_incident") {
    const id = data.incident_id;
    if (typeof id !== "string" || !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(id)) {
      return "/admin";
    }
    return `/admin/tally/incidents/${id}`;
  }
  if (typeof data.route === "string" && data.route.startsWith("/")) {
    return data.route;
  }
  const type = data.type ?? data.screen;
  const orderId = data.order_id ?? data.orderId;
  if ((type === "order" || type === "order_status") && orderId) {
    return `/admin/order/status/${orderId}`;
  }
  if (type === "item_assignment" || type === "item") {
    return "/admin/items";
  }
  return "/";
}

self.addEventListener("push", function (event) {
  const data = event.data.json();

  const tag = data.screen === "tally_incident" && targetForPush(data) !== "/admin" &&
    typeof data.notification_id === "string" && data.notification_id.startsWith(`${data.incident_id}:`)
    ? data.notification_id : undefined;
  event.waitUntil(self.registration.showNotification(data.title, {
    body: data.body,
    icon: "/web-app-manifest-192x192.png",
    data: data,
    tag,
  }));
});

self.addEventListener("notificationclick", function (event) {
  event.notification.close();
  const url = targetForPush(event.notification.data || {});

  event.waitUntil(
    clients
      .matchAll({ type: "window", includeUncontrolled: true })
      .then((windowClients) => {
        for (const client of windowClients) {
          if (client.url.startsWith(self.location.origin) && "navigate" in client) {
            return client.navigate(url).then(() => client.focus());
          }
        }
        return clients.openWindow(url);
      }),
  );
});
