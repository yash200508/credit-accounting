// Financial pages and API responses must always come from the network.
self.addEventListener('install', () => self.skipWaiting())
self.addEventListener('activate', event => event.waitUntil(self.clients.claim()))
self.addEventListener('push', event => {
  const info = event.data?.json() || {};
  event.waitUntil(self.registration.showNotification('Bunkwise', {
    body:info.notification?.body || info.data?.body || 'Open your account for an update',
    icon:'/icon192.png', tag:info.data?.id
  }));
});
self.addEventListener('notificationclick',event=>{
  event.notification.close()
  event.waitUntil(self.clients.matchAll({type:'window'}).then(list=>list[0]?.focus() || self.clients.openWindow('/')))
});
