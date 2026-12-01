(() => {
  const roots = [globalThis.chrome, globalThis.browser].filter((api) => api && typeof api === 'object');
  if (!roots.length) return;

  const runtime = roots[0].runtime;

  const makeEvent = () => {
    const listeners = new Set();
    return {
      addListener: (listener) => listeners.add(listener),
      removeListener: (listener) => listeners.delete(listener),
      hasListener: (listener) => listeners.has(listener),
      hasListeners: () => listeners.size > 0,
      addRules() {},
      removeRules() {},
      getRules: () => [],
    };
  };

  const respond = (callback, value) => {
    if (typeof callback !== 'function') return Promise.resolve(value);

    queueMicrotask(() => callback(value));
    return undefined;
  };

  const refuse = (callback, message) => {
    if (typeof callback !== 'function') return Promise.reject(new Error(message));

    queueMicrotask(() => {
      try {
        Object.defineProperty(runtime, 'lastError', { configurable: true, get: () => ({ message }) });
      } catch (e) {}
      try {
        callback();
      } finally {
        try { delete runtime.lastError; } catch (e) {}
      }
    });
    return undefined;
  };

  const callbackOf = (...args) => args.find((arg) => typeof arg === 'function');

  const show = (options) => {
    try {
      Promise.resolve(runtime.sendNativeMessage('dev.gustaf.berth.notifications', { title: String(options.title ?? ''), message: String(options.message ?? '') })).catch(() => {});
    } catch (e) {}
  };

  const notifications = (() => {
    const open = new Map();
    let counter = 0;
    return {
      create(...args) {
        const id = typeof args[0] === 'string' ? args[0] : 'berth-' + ++counter;
        const options = args.find((arg) => arg && typeof arg === 'object') ?? {};
        open.set(id, options);
        show(options);
        return respond(callbackOf(...args), id);
      },
      update(id, options, callback) {
        const known = open.has(id);
        if (known) open.set(id, { ...open.get(id), ...options });
        return respond(callback, known);
      },
      clear: (id, callback) => respond(callback, open.delete(id)),
      getAll: (callback) => respond(callback, Object.fromEntries(open)),
      getPermissionLevel: (callback) => respond(callback, 'granted'),
      onClicked: makeEvent(),
      onButtonClicked: makeEvent(),
      onClosed: makeEvent(),
      onShowSettings: makeEvent(),
      onPermissionLevelChanged: makeEvent(),
    };
  })();

  const setting = () => ({
    get: (details, callback) => respond(callbackOf(details, callback), { value: false, levelOfControl: 'not_controllable' }),
    set: (details, callback) => (callback ? refuse(callback, 'This setting is controlled by the browser.') : Promise.resolve()),
    clear: (details, callback) => (callback ? refuse(callback, 'This setting is controlled by the browser.') : Promise.resolve()),
    onChange: makeEvent(),
  });

  const settings = () => new Proxy({}, {
    get: (target, name) => (typeof name === 'string' ? (target[name] ??= setting()) : undefined),
  });

  const privacy = { network: settings(), services: settings(), websites: settings() };

  const management = (() => {
    const text = (value) => {
      const key = /^__MSG_(.+)__$/.exec(value ?? '')?.[1];
      return key && roots[0].i18n ? roots[0].i18n.getMessage(key) || value : value;
    };
    const self = () => {
      const manifest = runtime.getManifest();
      return {
        id: runtime.id,
        name: text(manifest.name),
        shortName: text(manifest.short_name ?? manifest.name),
        description: text(manifest.description ?? ''),
        version: manifest.version,
        versionName: manifest.version_name ?? manifest.version,
        homepageUrl: manifest.homepage_url ?? '',
        optionsUrl: manifest.options_page ? runtime.getURL(manifest.options_page) : '',
        permissions: manifest.permissions ?? [],
        hostPermissions: manifest.host_permissions ?? [],
        icons: Object.entries(manifest.icons ?? {}).map(([size, url]) => ({ size: Number(size), url: runtime.getURL(url) })),
        type: 'extension',
        installType: 'normal',
        enabled: true,
        mayDisable: false,
        isApp: false,
        offlineEnabled: false,
      };
    };
    return {
      getSelf: (callback) => respond(callback, self()),
      getAll: (callback) => respond(callback, [self()]),
      get: (id, callback) => (id === runtime.id ? respond(callback, self()) : refuse(callback, 'Failed to find extension ' + id)),
      getPermissionWarningsById: (id, callback) => respond(callback, []),
      setEnabled: (id, enabled, callback) => respond(callback, undefined),
      uninstallSelf: (options, callback) => refuse(callback, 'Berth does not uninstall extensions from the extension itself.'),
      onInstalled: makeEvent(),
      onUninstalled: makeEvent(),
      onEnabled: makeEvent(),
      onDisabled: makeEvent(),
    };
  })();

  const managed = {
    get: (keys, callback) => respond(callbackOf(keys, callback), keys && typeof keys === 'object' && !Array.isArray(keys) ? { ...keys } : {}),
    getBytesInUse: (keys, callback) => respond(callbackOf(keys, callback), 0),
    onChanged: makeEvent(),
  };

  const onCreatedNavigationTarget = makeEvent();

  const fill = (target, members) => {
    for (const [name, value] of Object.entries(members)) {
      if (name in target) continue;

      try { target[name] = value; } catch (e) {}
    }
  };

  const extend = (api, key, members) => {
    if (!api[key]) return;

    const wrap = (target) => {
      fill(target, members);
      const missing = Object.fromEntries(Object.entries(members).filter(([name]) => !(name in target)));
      if (!Object.keys(missing).length) return target;

      return new Proxy(target, {
        get: (real, name) => (name in missing ? missing[name] : typeof real[name] === 'function' ? real[name].bind(real) : real[name]),
        has: (real, name) => name in missing || name in real,
      });
    };
    let wrapped = wrap(api[key]);
    try {
      Object.defineProperty(api, key, { configurable: true, enumerable: true, get: () => wrapped, set: (value) => { wrapped = wrap(value); } });
    } catch (e) {
      console.warn('Berth could not add ' + Object.keys(members).join(', ') + ' to ' + key);
    }
  };

  for (const api of roots) {
    fill(api, { notifications, privacy, management });
    extend(api, 'storage', { managed });
    extend(api, 'webNavigation', { onCreatedNavigationTarget });
  }
})();
