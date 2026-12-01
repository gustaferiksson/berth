const history = [];

async function describe(call) {
  try {
    const window = await call();
    return window ? "window " + window.id + " tabs " + (window.tabs?.length ?? "n/a") : "none";
  } catch (error) {
    return "error " + error.message;
  }
}

async function probe(reason) {
  const current = await describe(() => chrome.windows.getCurrent({ populate: true }));
  const lastFocused = await describe(() => chrome.windows.getLastFocused({ populate: true }));
  const active = await chrome.tabs.query({ active: true, currentWindow: true });
  const all = await chrome.windows.getAll({ populate: true });
  const windows = all.map((window) => window.id + ":" + window.tabs.length).join(",");
  history.push(reason + " getCurrent " + current + ", getLastFocused " + lastFocused + ", active tabs in current window " + active.length + ", windows " + windows);
  chrome.action.setTitle({ title: history.join(" | ") });
}

probe("start");
chrome.tabs.onCreated.addListener(() => probe("tab created"));
chrome.tabs.onActivated.addListener(() => probe("tab activated"));
chrome.windows.onCreated.addListener(() => probe("window created"));
chrome.windows.onFocusChanged.addListener(() => probe("focus changed"));
setTimeout(() => probe("late"), 6000);
