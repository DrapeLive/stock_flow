self.addEventListener("install", () => {
  self.skipWaiting();
});

self.addEventListener("activate", (event) => {
  event.waitUntil(self.clients.claim());
});

function targetForPush(data) {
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

  self.registration.showNotification(data.title, {
    body: data.body,
    icon: "/web-app-manifest-192x192.png",
    data: data,
  });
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
