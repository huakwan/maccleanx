(() => {
  "use strict";

  const REPO_RELEASE_API = "https://api.github.com/repos/huakwan/maczestkit/releases/latest";

  /* ------------------------------------------------------------------------
     1. Interactive 9-Module Feature Showcase
     ------------------------------------------------------------------------ */
  function initFeatureShowcase() {
    const showcase = document.getElementById("feature-showcase");
    if (!showcase) return;

    const tabs = Array.from(showcase.querySelectorAll('[role="tab"][data-module]'));
    const panels = Array.from(showcase.querySelectorAll('[role="tabpanel"]'));
    if (!tabs.length) return;

    function activateModule(moduleId, focusTab = false) {
      showcase.setAttribute("data-theme", moduleId);
      document.body.setAttribute("data-active-theme", moduleId);

      for (const tab of tabs) {
        const isTarget = tab.dataset.module === moduleId;
        tab.classList.toggle("is-active", isTarget);
        tab.setAttribute("aria-selected", String(isTarget));
        tab.setAttribute("tabindex", isTarget ? "0" : "-1");
        if (isTarget && focusTab) {
          tab.focus();
        }
      }

      const targetPanelId = `panel-${moduleId}`;
      for (const panel of panels) {
        const isTarget = panel.id === targetPanelId;
        panel.hidden = !isTarget;
        panel.classList.toggle("is-active", isTarget);
      }
    }

    for (const tab of tabs) {
      tab.addEventListener("click", () => {
        activateModule(tab.dataset.module);
      });

      tab.addEventListener("keydown", (event) => {
        const currentIndex = tabs.indexOf(tab);
        let nextIndex = null;

        if (event.key === "ArrowDown" || event.key === "ArrowRight") {
          nextIndex = (currentIndex + 1) % tabs.length;
        } else if (event.key === "ArrowUp" || event.key === "ArrowLeft") {
          nextIndex = (currentIndex - 1 + tabs.length) % tabs.length;
        } else if (event.key === "Home") {
          nextIndex = 0;
        } else if (event.key === "End") {
          nextIndex = tabs.length - 1;
        }

        if (nextIndex !== null) {
          event.preventDefault();
          activateModule(tabs[nextIndex].dataset.module, true);
        }
      });
    }
  }

  /* ------------------------------------------------------------------------
     2. Install Method Tabs & Hero Shortcut
     ------------------------------------------------------------------------ */
  function initInstallTabs() {
    const tabs = Array.from(document.querySelectorAll('[role="tab"][data-install-tab]'));
    const panels = Array.from(document.querySelectorAll(".install-panel"));
    if (!tabs.length) return;

    function activateInstallTab(methodId, focusTab = false) {
      for (const tab of tabs) {
        const isTarget = tab.dataset.installTab === methodId;
        tab.classList.toggle("is-active", isTarget);
        tab.setAttribute("aria-selected", String(isTarget));
        tab.setAttribute("tabindex", isTarget ? "0" : "-1");
        if (isTarget && focusTab) {
          tab.focus();
        }
      }

      const targetPanelId = `install-panel-${methodId}`;
      for (const panel of panels) {
        const isTarget = panel.id === targetPanelId;
        panel.hidden = !isTarget;
        panel.classList.toggle("is-active", isTarget);
      }
    }

    for (const tab of tabs) {
      tab.addEventListener("click", () => {
        activateInstallTab(tab.dataset.installTab);
      });

      tab.addEventListener("keydown", (event) => {
        const currentIndex = tabs.indexOf(tab);
        let nextIndex = null;

        if (event.key === "ArrowRight" || event.key === "ArrowDown") {
          nextIndex = (currentIndex + 1) % tabs.length;
        } else if (event.key === "ArrowLeft" || event.key === "ArrowUp") {
          nextIndex = (currentIndex - 1 + tabs.length) % tabs.length;
        }

        if (nextIndex !== null) {
          event.preventDefault();
          activateInstallTab(tabs[nextIndex].dataset.installTab, true);
        }
      });
    }

    const triggers = document.querySelectorAll("[data-select-install]");
    for (const trigger of triggers) {
      trigger.addEventListener("click", () => {
        const targetMethod = trigger.dataset.selectInstall;
        if (targetMethod) {
          activateInstallTab(targetMethod);
        }
      });
    }
  }

  /* ------------------------------------------------------------------------
     3. Copy-to-Clipboard Buttons
     ------------------------------------------------------------------------ */
  function fallbackCopy(text) {
    const textarea = document.createElement("textarea");
    textarea.value = text;
    textarea.setAttribute("readonly", "");
    textarea.style.position = "fixed";
    textarea.style.opacity = "0";
    textarea.style.pointerEvents = "none";
    document.body.appendChild(textarea);
    textarea.select();

    let copied = false;
    try {
      copied = document.execCommand("copy");
    } catch {
      copied = false;
    }

    document.body.removeChild(textarea);
    return copied;
  }

  function initCopyButtons() {
    const buttons = document.querySelectorAll(".copy-btn[data-copy]");
    for (const btn of buttons) {
      let resetTimer = null;

      btn.addEventListener("click", async () => {
        const text = btn.dataset.copy;
        if (!text) return;

        let success = false;
        if (navigator.clipboard && window.isSecureContext) {
          try {
            await navigator.clipboard.writeText(text);
            success = true;
          } catch {
            success = fallbackCopy(text);
          }
        } else {
          success = fallbackCopy(text);
        }

        if (!success) return;

        const label = btn.querySelector(".copy-label");
        if (label) {
          if (!btn.dataset.originalLabel) {
            btn.dataset.originalLabel = label.textContent;
          }
          label.textContent = "Copied!";
        }
        btn.classList.add("is-copied");

        if (resetTimer) {
          clearTimeout(resetTimer);
        }
        resetTimer = setTimeout(() => {
          if (label && btn.dataset.originalLabel) {
            label.textContent = btn.dataset.originalLabel;
          }
          btn.classList.remove("is-copied");
        }, 2000);
      });
    }
  }

  /* ------------------------------------------------------------------------
     4. Dynamic GitHub Releases Loader (with static v1.3.1 fallback)
     ------------------------------------------------------------------------ */
  function formatMegabytes(bytes) {
    if (!Number.isFinite(bytes) || bytes <= 0) return null;
    const mb = bytes / (1024 * 1024);
    return `${mb.toFixed(1)} MB`;
  }

  async function loadLatestRelease() {
    try {
      const response = await fetch(REPO_RELEASE_API, {
        headers: { Accept: "application/vnd.github+json" },
      });
      if (!response.ok) return;

      const release = await response.json();
      const tag = typeof release.tag_name === "string" ? release.tag_name.trim() : "";
      const assets = Array.isArray(release.assets) ? release.assets : [];
      const dmgAsset = assets.find(
        (asset) => typeof asset?.name === "string" && asset.name.toLowerCase().endsWith(".dmg")
      );

      if (tag) {
        const displayTag = tag.startsWith("v") ? tag : `v${tag}`;
        for (const el of document.querySelectorAll("[data-version-badge]")) {
          el.textContent = displayTag;
        }
      }

      if (dmgAsset && typeof dmgAsset.browser_download_url === "string") {
        for (const link of document.querySelectorAll("[data-dmg-link]")) {
          link.setAttribute("href", dmgAsset.browser_download_url);
        }

        for (const nameEl of document.querySelectorAll("[data-dmg-filename]")) {
          if (nameEl.tagName === "SPAN") {
            nameEl.textContent = `Download ${dmgAsset.name}`;
          } else {
            nameEl.textContent = dmgAsset.name;
          }
        }

        const formattedSize = formatMegabytes(dmgAsset.size);
        const versionText = tag ? (tag.startsWith("v") ? tag : `v${tag}`) : "Latest";
        const metaText = formattedSize
          ? `${versionText} · ${formattedSize} · Universal DMG`
          : `${versionText} · Universal DMG`;

        for (const metaEl of document.querySelectorAll("[data-dmg-meta]")) {
          metaEl.textContent = metaText;
        }
      }
    } catch {
      // Keep static fallback links and v1.3.1 text silently when offline or rate-limited.
    }
  }

  /* ------------------------------------------------------------------------
     5. Subtle Scroll Reveal
     ------------------------------------------------------------------------ */
  function initScrollReveal() {
    const sections = document.querySelectorAll(".reveal");
    if (!sections.length) return;

    const prefersReducedMotion =
      window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;

    if (prefersReducedMotion || !("IntersectionObserver" in window)) {
      for (const section of sections) {
        section.classList.add("is-visible");
      }
      return;
    }

    const observer = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (entry.isIntersecting) {
            entry.target.classList.add("is-visible");
            observer.unobserve(entry.target);
          }
        }
      },
      { threshold: 0.08, rootMargin: "0px 0px -40px 0px" }
    );

    for (const section of sections) {
      observer.observe(section);
    }
  }

  /* ------------------------------------------------------------------------
     Initialize
     ------------------------------------------------------------------------ */
  document.addEventListener("DOMContentLoaded", () => {
    initFeatureShowcase();
    initInstallTabs();
    initCopyButtons();
    initScrollReveal();
    loadLatestRelease();
  });
})();
