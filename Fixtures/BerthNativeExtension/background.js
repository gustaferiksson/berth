const host = "dev.berth.fixture.host";
chrome.action.setBadgeText({ text: "S" });
async function run() {
  try {
    const reply = await chrome.runtime.sendNativeMessage(host, { text: "ping" });
    chrome.action.setBadgeText({ text: reply && reply.text === "pong" ? "OK" : "BAD" });
  } catch (error) {
    chrome.action.setBadgeText({ text: "ERR" });
    return;
  }
  const port = chrome.runtime.connectNative(host);
  port.onMessage.addListener((message) => chrome.action.setBadgeText({ text: message.text === "pong" ? "OK2" : "BAD2" }));
  port.onDisconnect.addListener(() => chrome.action.setBadgeText({ text: "DISC" }));
  port.postMessage({ text: "ping" });
}
run();
