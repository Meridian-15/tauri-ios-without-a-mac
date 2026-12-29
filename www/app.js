(function () {
  var bridgeEl = document.getElementById("bridge");
  var osEl = document.getElementById("os");
  var archEl = document.getElementById("arch");
  var viewportEl = document.getElementById("viewport");
  var countEl = document.getElementById("count");
  var button = document.getElementById("counter-btn");

  function updateViewport() {
    viewportEl.textContent = window.innerWidth + " x " + window.innerHeight;
  }

  updateViewport();
  window.addEventListener("resize", updateViewport);

  var count = 0;
  button.addEventListener("click", function () {
    count += 1;
    countEl.textContent = String(count);
  });

  var invoke =
    window.__TAURI__ &&
    window.__TAURI__.core &&
    typeof window.__TAURI__.core.invoke === "function"
      ? window.__TAURI__.core.invoke
      : null;

  if (!invoke) {
    bridgeEl.textContent = "browser only";
    osEl.textContent = "web";
    archEl.textContent = "n/a";
    return;
  }

  invoke("runtime_info")
    .then(function (info) {
      bridgeEl.textContent = "connected";
      osEl.textContent = info.os || "unknown";
      archEl.textContent = info.arch || "unknown";
    })
    .catch(function (err) {
      bridgeEl.textContent = "error";
      osEl.textContent = String(err);
      archEl.textContent = "n/a";
    });
})();
