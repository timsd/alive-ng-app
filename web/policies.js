(function () {
  var STORAGE_KEY = 'zavtech_policy_theme';
  var root = document.documentElement;

  function applyTheme(theme) {
    root.setAttribute('data-theme', theme);
    var btn = document.getElementById('theme-toggle');
    if (btn) {
      var isLight = theme === 'light';
      btn.setAttribute('aria-pressed', String(isLight));
      btn.innerHTML = isLight
        ? '<span aria-hidden="true">&#9790;</span> Dark mode'
        : '<span aria-hidden="true">&#9728;</span> Light mode';
    }
  }

  var saved = null;
  try { saved = localStorage.getItem(STORAGE_KEY); } catch (_) {}
  applyTheme(saved === 'light' || saved === 'dark' ? saved : 'dark');

  var toggleBtn = document.getElementById('theme-toggle');
  if (toggleBtn) {
    toggleBtn.addEventListener('click', function () {
      var next = root.getAttribute('data-theme') === 'light' ? 'dark' : 'light';
      applyTheme(next);
      try { localStorage.setItem(STORAGE_KEY, next); } catch (_) {}
    });
  }

  var sidebar = document.getElementById('section-sidebar') || document.querySelector('.sidebar');
  var backdrop = document.getElementById('sidebar-backdrop');
  var menuBtn = document.getElementById('sidebar-toggle');
  var tocTrigger = document.getElementById('mobile-toc-trigger');
  var tocCurrent = document.getElementById('mobile-toc-current');
  var closeBtn = sidebar ? sidebar.querySelector('.sidebar-close') : null;

  function setDrawerOpen(open) {
    if (!sidebar) return;
    sidebar.classList.toggle('open', open);
    if (backdrop) {
      backdrop.classList.toggle('open', open);
      backdrop.hidden = !open;
    }
    if (menuBtn) menuBtn.setAttribute('aria-expanded', String(open));
    if (tocTrigger) tocTrigger.setAttribute('aria-expanded', String(open));
    document.body.style.overflow = open ? 'hidden' : '';
  }

  if (menuBtn && sidebar) {
    menuBtn.addEventListener('click', function () {
      setDrawerOpen(!sidebar.classList.contains('open'));
    });
  }
  if (tocTrigger && sidebar) {
    tocTrigger.addEventListener('click', function () {
      setDrawerOpen(true);
    });
  }
  if (closeBtn) {
    closeBtn.addEventListener('click', function () {
      setDrawerOpen(false);
    });
  }
  if (backdrop) {
    backdrop.addEventListener('click', function () {
      setDrawerOpen(false);
    });
  }
  document.addEventListener('keydown', function (e) {
    if (e.key === 'Escape' && sidebar && sidebar.classList.contains('open')) {
      setDrawerOpen(false);
    }
  });
  window.addEventListener('resize', function () {
    if (window.innerWidth > 860 && sidebar && sidebar.classList.contains('open')) {
      setDrawerOpen(false);
    }
  });

  function headerOffset() {
    var header = document.querySelector('.top-header');
    return (header ? header.getBoundingClientRect().height : 104) + 20;
  }

  function setActiveSidebar(id) {
    var links = document.querySelectorAll('.sidebar a[href^="#"]');
    links.forEach(function (a) {
      var isMatch = a.getAttribute('href') === '#' + id;
      a.classList.toggle('active', isMatch);
      if (isMatch && tocCurrent) {
        tocCurrent.textContent = a.textContent.trim();
      }
    });
  }

  var sections = Array.prototype.slice.call(document.querySelectorAll('main section[id]'));
  var lockUntil = 0;

  function scrollToSection(id, smooth) {
    var el = document.getElementById(id);
    if (!el) return;
    var y = 0;
    if (sections.length === 0 || sections[0].id !== id) {
      // Aim directly at the top of the section cleanly below the sticky header
      y = Math.max(0, el.getBoundingClientRect().top + window.scrollY - headerOffset());
    }
    lockUntil = Date.now() + (smooth ? 700 : 100);
    window.scrollTo({ top: y, behavior: smooth ? 'smooth' : 'auto' });
    setActiveSidebar(id);
  }

  document.querySelectorAll('a[href^="#"]').forEach(function (link) {
    link.addEventListener('click', function (e) {
      var href = link.getAttribute('href') || '';
      var id = href.slice(1);
      if (!id || !document.getElementById(id)) return;
      e.preventDefault();
      if (sidebar && sidebar.classList.contains('open')) {
        setDrawerOpen(false);
      }
      if (history.replaceState) {
        history.replaceState(null, '', '#' + id);
      }
      scrollToSection(id, true);
    });
  });

  // Update active sidebar highlight while scrolling
  if (sections.length > 0) {
    var tick = false;
    window.addEventListener('scroll', function () {
      if (tick || Date.now() < lockUntil) return;
      tick = true;
      window.requestAnimationFrame(function () {
        var cutoff = headerOffset() + 16;
        var current = sections[0].id;
        for (var i = 0; i < sections.length; i++) {
          var rect = sections[i].getBoundingClientRect();
          if (rect.top <= cutoff) {
            current = sections[i].id;
          }
        }
        setActiveSidebar(current);
        tick = false;
      });
    }, { passive: true });
  }

  // Align initial hash accurately on page load
  if (window.location.hash && window.location.hash.length > 1) {
    var initialId = window.location.hash.slice(1);
    window.addEventListener('load', function () {
      setTimeout(function () { scrollToSection(initialId, false); }, 20);
    });
  }

  // Safety Center pill switcher (Products | Safety | Settings)
  var safetyTabs = document.querySelectorAll('[data-safety-tab]');
  var safetyPanels = document.querySelectorAll('[data-safety-panel]');
  function activateSafetyTab(target) {
    safetyTabs.forEach(function (t) {
      var active = t.getAttribute('data-safety-tab') === target;
      t.classList.toggle('active', active);
      t.setAttribute('aria-selected', String(active));
    });
    safetyPanels.forEach(function (panel) {
      var match = panel.getAttribute('data-safety-panel') === target;
      panel.classList.toggle('active', match);
      panel.hidden = !match;
      panel.style.display = match ? 'block' : 'none';
    });
  }
  if (safetyTabs.length > 0 && safetyPanels.length > 0) {
    var initialSafetyTab = 'products';
    var hashTab = (window.location.hash || '').replace('#', '').toLowerCase();
    if (hashTab === 'safety' || hashTab === 'settings' || hashTab === 'products') {
      initialSafetyTab = hashTab;
    }
    activateSafetyTab(initialSafetyTab);
    safetyTabs.forEach(function (tab) {
      tab.addEventListener('click', function () {
        var target = tab.getAttribute('data-safety-tab');
        if (!target) return;
        activateSafetyTab(target);
        if (history.replaceState) {
          history.replaceState(null, '', '#' + target);
        }
      });
    });
  }
})();
