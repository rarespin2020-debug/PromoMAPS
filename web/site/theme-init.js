(function () {
  "use strict";
  try {
    var root = document.documentElement;
    var savedTheme = localStorage.getItem("promoro_theme_v1");
    if (savedTheme === "light") {
      root.removeAttribute("data-theme");
    } else if (savedTheme === "dark") {
      root.setAttribute("data-theme", "dark");
    }
    var savedSize = localStorage.getItem("promomap_text_size");
    if (savedSize === "large" || savedSize === "xlarge") {
      root.setAttribute("data-text-size", savedSize);
    } else if (savedSize === "normal") {
      root.removeAttribute("data-text-size");
    }
  } catch (_) {}
})();
