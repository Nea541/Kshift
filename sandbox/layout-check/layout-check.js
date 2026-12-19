(() => {
  "use strict";

  const shell = document.getElementById("layout-check-shell");
  const controls = {
    viewport: document.getElementById("check-viewport"),
    theme: document.getElementById("check-theme"),
    sidebar: document.getElementById("check-sidebar"),
    drawer: document.getElementById("check-drawer"),
    dataset: document.getElementById("check-dataset")
  };
  const status = {
    overall: document.getElementById("check-overall"),
    detail: document.getElementById("check-detail"),
    slots: document.getElementById("check-status-slots"),
    overflow: document.getElementById("check-status-overflow"),
    truncation: document.getElementById("check-status-truncation"),
    collapsed: document.getElementById("check-status-collapsed"),
    theme: document.getElementById("check-status-theme"),
    breakpoint: document.getElementById("check-status-breakpoint")
  };
  const groupsRoot = document.getElementById("fixture-groups");
  const controlsBar = document.querySelector(".check-controls");
  const presetButtons = Array.from(document.querySelectorAll("[data-check-preset]"));

  const QUERY_KEYS = ["viewport", "theme", "sidebar", "drawer", "dataset"];
  let fixtureData = null;

  function setText(id, value) {
    const element = document.getElementById(id);
    if (!element) return;
    const text = String(value ?? "");
    element.textContent = text;
    element.setAttribute("title", text);
  }

  function node(tag, className, text) {
    const element = document.createElement(tag);
    if (className) element.className = className;
    if (text !== undefined) element.textContent = text;
    return element;
  }

  function renderNav(data, long) {
    const nav = document.getElementById("fixture-nav");
    nav.replaceChildren();
    for (const item of data.staticFill.sidebar.items) {
      const label = long ? (item.longLabel || item.label) : item.label;
      const link = node("a", "check-nav-item");
      link.href = "#";
      link.title = label;
      if (item.id === "issues") link.setAttribute("aria-current", "page");
      const icon = node("span", "nav-icon", item.icon);
      const text = node("span", "nav-label fixture-truncate", label);
      link.append(icon, text);
      link.addEventListener("click", (event) => event.preventDefault());
      nav.appendChild(link);
    }
    const mobileItems = Array.from(document.querySelectorAll(".check-mobile-sidebar .check-mobile-item"));
    mobileItems.forEach((item, index) => {
      const source = data.staticFill.sidebar.items[index];
      const labelElement = item.querySelector(".fixture-truncate");
      if (!source || !labelElement) return;
      const label = long ? (source.longLabel || source.label) : source.label;
      labelElement.textContent = label;
      item.title = label;
    });
  }

  function renderViewSwitch(data) {
    const root = document.getElementById("fixture-view-switch");
    root.replaceChildren();
    data.staticFill.toolbar.views.forEach((label, index) => {
      const segment = node("span", `check-segment${index === 0 ? " is-active" : ""}`, label);
      root.appendChild(segment);
    });
  }

  function renderSummary(data, long) {
    const root = document.getElementById("fixture-summary");
    root.replaceChildren();
    for (const item of data.staticFill.summary) {
      const card = node("div", "check-summary-card");
      const label = node("span", "check-summary-label fixture-truncate", long ? (item.longLabel || item.label) : item.label);
      label.title = label.textContent;
      const value = node("span", "check-summary-value", item.value);
      card.append(label, value);
      root.appendChild(card);
    }
  }

  function taskRow(item, long, groupId) {
    const row = node("div", "check-task-row");
    const main = node("div", "check-task-main");
    main.append(node("span", "check-check"));
    const copy = node("div", "check-task-copy");
    const titleText = long ? (item.longTitle || item.title) : item.title;
    const title = node("span", "check-task-title fixture-clamp", titleText);
    title.title = titleText;
    const meta = node("span", "check-task-meta fixture-truncate", `${groupId.toUpperCase()} · 静态填充`);
    meta.title = meta.textContent;
    copy.append(title, meta);
    main.appendChild(copy);

    const statusCell = node("div", "check-cell");
    statusCell.appendChild(node("span", "check-chip", item.status));
    const priorityCell = node("div", "check-cell");
    priorityCell.appendChild(node("span", "check-chip check-chip--priority", item.priority));
    const assigneeText = long ? (item.longAssignee || item.assignee) : item.assignee;
    const assignee = node("div", "check-cell fixture-truncate", assigneeText);
    assignee.title = assigneeText;
    const date = node("div", "check-cell fixture-truncate", item.date);
    date.title = item.date;
    row.append(main, statusCell, priorityCell, assignee, date);
    return row;
  }

  function renderGroups(data, long) {
    groupsRoot.replaceChildren();
    for (const group of data.staticFill.groups) {
      const card = node("section", "check-group");
      card.dataset.groupId = group.id;
      card.dataset.collapsed = String(Boolean(group.collapsed));
      const head = node("div", "check-group-head");
      const title = node("div", "check-group-title");
      const toggle = node("button", "check-group-toggle", group.collapsed ? "▸" : "▾");
      toggle.type = "button";
      toggle.dataset.groupToggle = "true";
      toggle.setAttribute("aria-expanded", String(!group.collapsed));
      title.append(toggle, node("span", "fixture-truncate", `${group.title} · ${group.count}`));
      head.appendChild(title);
      const body = node("div", "check-group-body");
      for (const item of group.items) body.appendChild(taskRow(item, long, group.id));
      card.append(head, body);
      groupsRoot.appendChild(card);
    }
  }

  function renderDrawer(data, long) {
    setText("fixture-drawer-title", long ? data.staticFill.drawer.longTitle : data.staticFill.drawer.title);
    setText("fixture-drawer-description", long ? data.staticFill.drawer.longDescription : data.staticFill.drawer.description);
    const fields = document.getElementById("fixture-drawer-fields");
    fields.replaceChildren();
    for (const [label, value] of data.staticFill.drawer.fields) {
      const row = node("div", "check-field");
      row.append(node("dt", "", label), node("dd", "fixture-truncate", value));
      fields.appendChild(row);
    }
  }

  function renderBottomNav(data, long) {
    const root = document.getElementById("fixture-bottom-nav");
    root.replaceChildren();
    data.staticFill.bottomNav.forEach((item, index) => {
      const entry = node("span", `check-bottom-item${index === 0 ? " is-active" : ""}`);
      if (index === 0) entry.setAttribute("aria-current", "page");
      entry.title = item.label;
      entry.append(node("span", "check-bottom-icon", item.icon), node("span", "fixture-truncate", item.label));
      root.appendChild(entry);
    });
  }

  function renderContent() {
    if (!fixtureData) return;
    const data = fixtureData;
    const long = controls.dataset.value === "long";
    const workspace = long ? data.staticFill.workspace.longName : data.staticFill.workspace.name;
    setText("fixture-workspace", workspace);
    setText("fixture-workspace-switcher", workspace);
    setText("fixture-project", data.staticFill.workspace.project);
    setText("fixture-breadcrumb", data.staticFill.header.breadcrumb);
    setText("fixture-action-primary", data.staticFill.header.actionPrimary);
    setText("fixture-action-secondary", data.staticFill.header.actionSecondary);
    setText("fixture-footer-name", data.staticFill.sidebar.footerName);
    setText("fixture-footer-role", data.staticFill.sidebar.footerRole);
    setText("fixture-page-title", long ? data.staticFill.page.longTitle : data.staticFill.page.title);
    setText("fixture-page-subtitle", data.staticFill.page.subtitle);
    setText("fixture-filter", data.staticFill.toolbar.filter);
    setText("fixture-create", data.staticFill.toolbar.create);
    renderNav(data, long);
    renderViewSwitch(data);
    renderSummary(data, long);
    renderGroups(data, long);
    renderDrawer(data, long);
    renderBottomNav(data, long);
  }

  function visible(element) {
    return element && element.getClientRects().length > 0;
  }

  function setChip(element, ok, text) {
    element.textContent = text;
    element.classList.toggle("is-pass", Boolean(ok));
    element.classList.toggle("is-fail", !ok);
  }

  function runChecks() {
    if (!fixtureData) return;
    const data = fixtureData;
    const viewport = controls.viewport.value;
    const theme = controls.theme.value;
    const sidebarState = controls.sidebar.value;
    const drawerState = controls.drawer.value;
    const dataset = controls.dataset.value;

    const slotElements = [shell, ...shell.querySelectorAll("[data-slot]")];
    const present = new Set(slotElements.map((element) => element.dataset.slot).filter(Boolean));
    const expected = data.contract.slotNames;
    const missingSlots = expected.filter((name) => !present.has(name));
    const unexpectedSlots = [...present].filter((name) => !expected.includes(name));
    const slotByName = new Map(slotElements.map((element) => [element.dataset.slot, element]));
    const filledSlots = expected.filter((name) => {
      const element = slotByName.get(name);
      return Boolean(element && element.textContent.trim().length > 0);
    });
    const slotsOk = missingSlots.length === 0 && unexpectedSlots.length === 0 && filledSlots.length === expected.length;

    const docOverflowOk = document.documentElement.scrollWidth <= window.innerWidth + 1;
    const shellOverflowOk = shell.scrollWidth <= shell.clientWidth + 1;
    const overflowOk = docOverflowOk && shellOverflowOk;

    const shellRect = shell.getBoundingClientRect();
    const truncateElements = Array.from(shell.querySelectorAll(".fixture-truncate")).filter(visible);
    const clampElements = Array.from(shell.querySelectorAll(".fixture-clamp, .fixture-clamp-4")).filter(visible);
    const truncationOk = truncateElements.length >= 8 && truncateElements.every((element) => {
      const style = getComputedStyle(element);
      const rect = element.getBoundingClientRect();
      return style.overflow === "hidden"
        && style.textOverflow === "ellipsis"
        && style.whiteSpace === "nowrap"
        && rect.left >= shellRect.left - 1
        && rect.right <= shellRect.right + 1;
    }) && clampElements.every((element) => {
      const style = getComputedStyle(element);
      const rect = element.getBoundingClientRect();
      return style.overflow === "hidden"
        && rect.left >= shellRect.left - 1
        && rect.right <= shellRect.right + 1;
    });

    const sidebar = shell.querySelector('[data-slot="app.sidebar"]');
    let sidebarAligned = true;
    if (sidebarState === "collapsed" && visible(sidebar)) {
      const sidebarRect = sidebar.getBoundingClientRect();
      const iconCenters = Array.from(sidebar.querySelectorAll(".nav-icon")).map((icon) => {
        const rect = icon.getBoundingClientRect();
        return rect.left + rect.width / 2;
      });
      const sidebarCenter = sidebarRect.left + sidebarRect.width / 2;
      sidebarAligned = sidebarRect.width <= 72
        && iconCenters.length > 0
        && iconCenters.every((center) => Math.abs(center - sidebarCenter) <= 2);
    }
    const visibleGroups = Array.from(shell.querySelectorAll(".check-group")).filter(visible);
    const groupBodiesHidden = visibleGroups
      .filter((group) => group.dataset.collapsed === "true")
      .every((group) => !visible(group.querySelector(".check-group-body")));
    const headRects = Array.from(shell.querySelectorAll(".check-group-head")).filter(visible).map((head) => head.getBoundingClientRect());
    const groupHeadsAligned = headRects.length < 2 || headRects.every((rect) => Math.abs(rect.left - headRects[0].left) <= 1 && Math.abs(rect.width - headRects[0].width) <= 1);
    const collapsedOk = sidebarAligned && groupBodiesHidden && groupHeadsAligned;

    const rootStyle = getComputedStyle(document.documentElement);
    const expectedTheme = data.themes[theme];
    const background = rootStyle.getPropertyValue("--fixture-bg").trim();
    const surface = rootStyle.getPropertyValue("--fixture-surface").trim();
    const foreground = rootStyle.getPropertyValue("--fixture-text").trim();
    const themeOk = document.documentElement.dataset.theme === theme
      && background === expectedTheme.background
      && surface === expectedTheme.surface
      && foreground === expectedTheme.text;

    const viewportConfig = data.viewports.find((item) => item.id === viewport);
    const shellRectAfter = shell.getBoundingClientRect();
    const breakpointOk = Boolean(viewportConfig)
      && shell.dataset.viewport === viewport
      && shellRectAfter.width <= viewportConfig.maxWidth + 1;

    const ok = slotsOk && overflowOk && truncationOk && collapsedOk && themeOk && breakpointOk;

    setChip(status.slots, slotsOk, `slots: ${present.size}/${expected.length}`);
    setChip(status.overflow, overflowOk, `overflow: ${overflowOk ? "none" : "detected"}`);
    setChip(status.truncation, truncationOk, `truncation: ${truncationOk ? "contained" : "failed"}`);
    setChip(status.collapsed, collapsedOk, `collapsed alignment: ${collapsedOk ? "ok" : "failed"}`);
    setChip(status.theme, themeOk, `theme: ${themeOk ? theme : "failed"}`);
    setChip(status.breakpoint, breakpointOk, `breakpoint: ${viewport} ${breakpointOk ? "ok" : "failed"}`);
    status.overall.textContent = ok ? "PASS" : "FAIL";
    status.detail.textContent = ok
      ? `PASS — ${present.size} 个 Slot 静态填充；${truncateElements.length} 个单行截断与 ${clampElements.length} 个多行截断元素受控；shell ${Math.round(shellRectAfter.width)}px；${theme} 主题已生效。`
      : `FAIL — slots ${slotsOk}; overflow ${overflowOk}; truncation ${truncationOk}; collapsed ${collapsedOk}; theme ${themeOk}; breakpoint ${breakpointOk}.`;

    window.__kshiftLayoutCheck = {
      ok,
      fixtureVersion: data.fixtureVersion,
      viewport,
      theme,
      sidebar: sidebarState,
      drawer: drawerState,
      dataset,
      checks: { slotsOk, overflowOk, truncationOk, collapsedOk, themeOk, breakpointOk },
      slotCoverage: {
        expected: expected.length,
        present: present.size,
        filled: filledSlots.length,
        missing: missingSlots,
        unexpected: unexpectedSlots
      },
      shellMetrics: {
        clientWidth: shell.clientWidth,
        scrollWidth: shell.scrollWidth,
        rectWidth: Math.round(shellRectAfter.width)
      },
      baselines: data.baselines
    };
  }

  function syncUrl() {
    if (!window.history || !window.history.replaceState) return;
    const params = new URLSearchParams();
    QUERY_KEYS.forEach((key) => params.set(key, controls[key].value));
    window.history.replaceState(null, "", `${window.location.pathname}?${params.toString()}${window.location.hash}`);
  }

  function applyState({ updateUrl = true } = {}) {
    document.documentElement.dataset.theme = controls.theme.value;
    shell.dataset.viewport = controls.viewport.value;
    shell.dataset.sidebar = controls.sidebar.value;
    shell.dataset.drawer = controls.drawer.value;
    shell.dataset.dataset = controls.dataset.value;
    renderContent();
    runChecks();
    if (updateUrl) syncUrl();
  }

  function applyQueryParams() {
    const params = new URLSearchParams(window.location.search);
    for (const key of QUERY_KEYS) {
      const value = params.get(key);
      if (value && Array.from(controls[key].options).some((option) => option.value === value)) {
        controls[key].value = value;
      }
    }
  }

  function applyPreset(button) {
    for (const key of QUERY_KEYS) {
      const value = button.dataset[key];
      if (value) controls[key].value = value;
    }
    applyState();
  }

  groupsRoot.addEventListener("click", (event) => {
    const button = event.target.closest ? event.target.closest("[data-group-toggle]") : null;
    if (!button) return;
    const group = button.closest(".check-group");
    const collapsed = group.dataset.collapsed === "true";
    group.dataset.collapsed = String(!collapsed);
    button.textContent = collapsed ? "▾" : "▸";
    button.setAttribute("aria-expanded", String(collapsed));
    runChecks();
  });

  for (const control of Object.values(controls)) {
    control.addEventListener("change", () => applyState());
  }
  presetButtons.forEach((button) => {
    button.addEventListener("click", () => applyPreset(button));
  });

  fetch("./fixture-data.json", { cache: "no-store" })
    .then((response) => {
      if (!response.ok) throw new Error(`fixture-data.json: HTTP ${response.status}`);
      return response.json();
    })
    .then((data) => {
      fixtureData = data;
      applyQueryParams();
      applyState({ updateUrl: false });
    })
    .catch((error) => {
      status.overall.textContent = "LOAD FAILED";
      status.detail.textContent = `无法加载 fixture-data.json：${error.message}。请通过本地 HTTP 服务打开本夹具。`;
      window.__kshiftLayoutCheck = { ok: false, error: error.message };
    });
})();
