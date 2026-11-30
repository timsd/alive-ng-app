{{flutter_js}}
{{flutter_build_config}}

// Custom ALIVE Nigeria Flutter Web bootstrap:
// - Omits deprecated flutter_service_worker.js registration so boot never
//   stalls waiting on service-worker handshakes or conflicts with sqflite_sw.js.
// - Reports real lifecycle progress (entry loaded -> engine initialized -> app
//   running) to the loading overlay in web/index.html so the progress bar never
//   appears frozen at 82%.
_flutter.loader.load({
  onEntrypointLoaded: async function (engineInitializer) {
    try {
      if (typeof window.setLoadingProgress === 'function') {
        window.setLoadingProgress(85, 'Initializing engine');
      }
    } catch (_) {}

    const appRunner = await engineInitializer.initializeEngine();

    try {
      if (typeof window.setLoadingProgress === 'function') {
        window.setLoadingProgress(95, 'Launching app');
      }
    } catch (_) {}

    await appRunner.runApp();
  },
});
