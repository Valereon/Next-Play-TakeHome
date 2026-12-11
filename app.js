const supabaseConfig = window.SUPABASE_CONFIG;

const statusMessage = document.querySelector("#status-message");
const boardElement = document.querySelector("#board");
const usernameInput = document.querySelector("#username-input");
const boardSelect = document.querySelector("#board-select");
const usernameForm = document.querySelector("#username-form");
const boardForm = document.querySelector("#board-form");
const taskForm = document.querySelector("#task-form");
const columnForm = document.querySelector("#column-form");
const taskDetailsDialog = document.querySelector("#task-details-dialog");
const taskDetailsTitle = document.querySelector("#task-details-title");
const taskDetailsDescription = document.querySelector("#task-details-description");
const taskDetailsMetadata = document.querySelector("#task-details-metadata");
const taskLabelOptions = document.querySelector("#task-label-options");
const boardLabelOptions = document.querySelector("#board-label-options");
const createLabelForm = document.querySelector("#create-label-form");
const taskLabelFeedback = document.querySelector("#task-label-feedback");
const taskMoveHistory = document.querySelector("#task-move-history");
const taskMoveHistoryStatus = document.querySelector("#task-move-history-status");
const { createClient } = window.supabase;
const relativeTimeFormatter = new Intl.RelativeTimeFormat(undefined, { numeric: "always" });

let supabaseClient;
let currentUsername;
let currentBoardId;
let currentColumns = [];
let currentLabels = [];
let currentTasks = [];
let currentLabelFilterIds = new Set();
let selectedTaskId;
let draggedTaskId;

function showMessage(message) {
  statusMessage.textContent = message;
}

function showError(context, error) {
  console.error(context, error);
  const migrationFunctions = [
    "get_or_create_profile",
    "list_user_boards",
    "create_user_board",
    "list_user_columns",
    "create_user_column",
    "list_user_tasks",
    "create_user_task",
    "move_user_task",
    "list_user_labels",
    "create_user_label",
    "set_user_task_labels",
    "list_user_task_moves"
  ];
  const missingMoveHistoryMigration = ["PGRST205", "PGRST202", "42P01", "42883"].includes(error.code)
    && ["task_move_history", "list_user_task_moves"].some((name) => error.message?.includes(name));
  if (missingMoveHistoryMigration) {
    showMessage(`${context}: Run supabase-task-move-history-migration.sql in the Supabase SQL Editor, then refresh.`);
    return;
  }
  const missingLabelsMigration = ["PGRST205", "PGRST202", "42883"].includes(error.code)
    && (["board_labels", "task_labels", "list_user_labels", "create_user_label", "set_user_task_labels"]
      .some((name) => error.message?.includes(name)));
  if (missingLabelsMigration) {
    showMessage(`${context}: Run supabase-labels-migration.sql in the Supabase SQL Editor, then refresh.`);
    return;
  }
  const missingMigrationObject = error.code === "PGRST205"
      && (error.message?.includes("profiles") || error.message?.includes("board_columns"))
    || ["PGRST202", "42883"].includes(error.code)
      && migrationFunctions.some((name) => error.message?.includes(name))
    || ["PGRST204", "42703"].includes(error.code)
      && ["owner_id", "created_by", "column_id"].some((name) => error.message?.includes(name));

  if (missingMigrationObject) {
    showMessage(`${context}: Run the latest supabase-assignees-migration.sql in the Supabase SQL Editor, then refresh.`);
    return;
  }
  showMessage(`${context}: ${error.message || "An unexpected error occurred."}`);
}

function isConfigured() {
  return Boolean(supabaseConfig?.url && supabaseConfig?.anonKey);
}

function updateActionButtons() {
  document.querySelector('[data-open-dialog="board-dialog"]').disabled = !currentUsername;
  document.querySelector('[data-open-dialog="task-dialog"]').disabled =
    !currentUsername || !currentBoardId;
  document.querySelector('[data-open-dialog="column-dialog"]').disabled =
    !currentUsername || !currentBoardId;
}

function createTaskCard(task) {
  const card = document.createElement("article");
  card.className = "task-card";
  card.draggable = true;
  card.tabIndex = 0;
  card.setAttribute("role", "button");
  card.dataset.taskId = task.id;

  const title = document.createElement("h3");
  title.textContent = task.title;
  card.append(title);

  const taskLabels = currentLabels.filter((label) => label.task_ids.includes(task.id));
  if (taskLabels.length > 0) {
    const labels = document.createElement("p");
    labels.className = "task-labels";
    labels.textContent = taskLabels.map((label) => label.title).join(", ");
    card.append(labels);
  }

  let dragged = false;
  card.addEventListener("click", () => {
    if (!dragged) openTaskDetails(task.id);
  });

  card.addEventListener("keydown", (event) => {
    if (event.key === "Enter" || event.key === " ") {
      event.preventDefault();
      openTaskDetails(task.id);
    }
  });

  card.addEventListener("dragstart", (event) => {
    draggedTaskId = task.id;
    dragged = true;
    card.classList.add("is-dragging");
    event.dataTransfer.effectAllowed = "move";
    event.dataTransfer.setData("text/plain", task.id);
  });

  card.addEventListener("dragend", () => {
    draggedTaskId = undefined;
    card.classList.remove("is-dragging");
    document.querySelectorAll(".column.is-drop-target")
      .forEach((column) => column.classList.remove("is-drop-target"));
    window.setTimeout(() => {
      dragged = false;
    });
  });

  return card;
}

function createColumnElement(column, tasks) {
  const section = document.createElement("section");
  section.className = "column";
  section.dataset.columnId = column.id;

  const heading = document.createElement("h2");
  heading.id = `column-heading-${column.id}`;
  heading.textContent = column.title;
  section.setAttribute("aria-labelledby", heading.id);

  const taskList = document.createElement("div");
  taskList.className = "task-list";
  taskList.append(...tasks
    .filter((task) => task.column_id === column.id)
    .filter(taskMatchesLabelFilter)
    .map(createTaskCard));
  section.append(heading, taskList);

  section.addEventListener("dragover", (event) => {
    event.preventDefault();
    event.dataTransfer.dropEffect = "move";
    section.classList.add("is-drop-target");
  });

  section.addEventListener("dragleave", (event) => {
    if (!section.contains(event.relatedTarget)) {
      section.classList.remove("is-drop-target");
    }
  });

  section.addEventListener("drop", async (event) => {
    event.preventDefault();
    section.classList.remove("is-drop-target");
    const taskId = event.dataTransfer.getData("text/plain") || draggedTaskId;
    try {
      await moveTask(taskId, column.id);
      showMessage("Task moved.");
    } catch (error) {
      showError("Could not move task", error);
    }
  });

  return section;
}

function renderBoard(tasks) {
  boardElement.replaceChildren(...currentColumns.map((column) => createColumnElement(column, tasks)));
}

function taskMatchesLabelFilter(task) {
  return [...currentLabelFilterIds].every((labelId) =>
    currentLabels.some((label) => label.id === labelId && label.task_ids.includes(task.id))
  );
}

function renderLabelFilter() {
  boardLabelOptions.replaceChildren();
  for (const label of currentLabels) {
    const wrapper = document.createElement("label");
    const checkbox = document.createElement("input");
    checkbox.type = "checkbox";
    checkbox.value = label.id;
    checkbox.checked = currentLabelFilterIds.has(label.id);
    checkbox.addEventListener("change", () => {
      if (checkbox.checked) currentLabelFilterIds.add(label.id);
      else currentLabelFilterIds.delete(label.id);
      renderBoard(currentTasks);
    });
    wrapper.append(checkbox, document.createTextNode(label.title));
    boardLabelOptions.append(wrapper);
  }
  boardLabelOptions.disabled = currentLabels.length === 0;
  document.querySelector("#clear-label-filter").disabled = currentLabelFilterIds.size === 0;
}

function renderTaskLabelOptions() {
  const task = currentTasks.find((item) => item.id === selectedTaskId);
  taskLabelOptions.replaceChildren();
  if (!task) {
    taskLabelOptions.disabled = true;
    return;
  }

  for (const label of currentLabels) {
    const wrapper = document.createElement("label");
    const checkbox = document.createElement("input");
    checkbox.type = "checkbox";
    checkbox.value = label.id;
    checkbox.checked = label.task_ids.includes(task.id);
    wrapper.append(checkbox, document.createTextNode(label.title));
    taskLabelOptions.append(wrapper);
  }
  taskLabelOptions.disabled = currentLabels.length === 0;
}

function openTaskDetails(taskId) {
  const task = currentTasks.find((item) => item.id === taskId);
  if (!task) return;

  selectedTaskId = task.id;
  taskLabelFeedback.textContent = "";
  taskDetailsTitle.textContent = task.title;
  taskDetailsDescription.textContent = task.description || "No description.";
  taskDetailsMetadata.replaceChildren();
  const metadata = [
    ["Created", task.created_at && new Date(task.created_at).toLocaleDateString()],
    ["Priority", task.priority],
    ["Due", task.due_date]
  ];
  for (const [label, value] of metadata) {
    if (!value) continue;
    const term = document.createElement("dt");
    term.textContent = `${label}:`;
    const description = document.createElement("dd");
    description.textContent = value;
    taskDetailsMetadata.append(term, description);
  }

  document.querySelector("#task-label-picker").open = false;
  createLabelForm.reset();
  createLabelForm.hidden = true;
  renderTaskLabelOptions();
  taskDetailsDialog.showModal();
  loadTaskMoveHistory(task.id);
}

function formatRelativeTime(timestamp) {
  const elapsedSeconds = Math.round((Date.now() - new Date(timestamp).getTime()) / 1000);
  if (Math.abs(elapsedSeconds) < 60) return "just now";

  const units = [
    ["year", 31536000],
    ["month", 2592000],
    ["week", 604800],
    ["day", 86400],
    ["hour", 3600],
    ["minute", 60]
  ];
  const [unit, secondsPerUnit] = units.find(([, seconds]) =>
    Math.abs(elapsedSeconds) >= seconds
  );
  return relativeTimeFormatter.format(-Math.round(elapsedSeconds / secondsPerUnit), unit);
}

async function loadTaskMoveHistory(taskId) {
  taskMoveHistory.replaceChildren();
  taskMoveHistoryStatus.textContent = "Loading move history...";
  try {
    const { data: moves, error } = await supabaseClient.rpc("list_user_task_moves", {
      p_username: currentUsername,
      p_task_id: taskId
    });
    if (error) throw error;
    if (selectedTaskId !== taskId) return;

    taskMoveHistoryStatus.textContent = moves.length === 0 ? "No moves yet." : "";
    taskMoveHistory.replaceChildren(...moves.map((move) => {
      const item = document.createElement("li");
      const sourceColumn = document.createElement("strong");
      sourceColumn.textContent = move.from_column;
      const destinationColumn = document.createElement("strong");
      destinationColumn.textContent = move.to_column;
      item.append(
        document.createTextNode("Moved from "),
        sourceColumn,
        document.createTextNode(" -> "),
        destinationColumn,
        document.createTextNode(` ${formatRelativeTime(move.moved_at)}`)
      );
      return item;
    }));
  } catch (error) {
    if (selectedTaskId !== taskId) return;
    showError("Could not load task move history", error);
    taskMoveHistoryStatus.textContent =
      `Could not load move history: ${error.message || "An unexpected error occurred."}`;
  }
}

async function loadBoards(preferredBoardId) {
  const previousBoardId = currentBoardId;
  let { data: boards, error } = await supabaseClient.rpc("list_user_boards", {
    p_username: currentUsername
  });
  if (error) throw error;

  if (boards.length === 0) {
    const { error: createError } = await supabaseClient.rpc("create_user_board", {
      p_username: currentUsername,
      p_title: "My Board"
    });
    if (createError) throw createError;

    const result = await supabaseClient.rpc("list_user_boards", {
      p_username: currentUsername
    });
    if (result.error) throw result.error;
    boards = result.data;
  }

  boardSelect.replaceChildren(...boards.map((board) => {
    const option = document.createElement("option");
    option.value = board.id;
    option.textContent = board.title;
    return option;
  }));
  boardSelect.disabled = false;

  currentBoardId = boards.some((board) => board.id === preferredBoardId)
    ? preferredBoardId
    : boards[0].id;
  if (currentBoardId !== previousBoardId) {
    currentLabelFilterIds.clear();
    currentTasks = [];
  }
  boardSelect.value = currentBoardId;
  updateActionButtons();
  await loadColumnsAndTasks();
}

async function loadColumnsAndTasks() {
  const { data: columns, error } = await supabaseClient.rpc("list_user_columns", {
    p_username: currentUsername,
    p_board_id: currentBoardId
  });
  if (error) throw error;

  currentColumns = columns;
  await loadLabels();
  await loadTasks();
}

async function loadLabels() {
  const { data: labels, error } = await supabaseClient.rpc("list_user_labels", {
    p_username: currentUsername,
    p_board_id: currentBoardId
  });
  if (error) throw error;

  currentLabels = labels;
  renderLabelFilter();
  renderTaskLabelOptions();
  renderBoard(currentTasks);
}

async function loadTasks() {
  boardElement.setAttribute("aria-busy", "true");
  try {
    const { data: tasks, error } = await supabaseClient.rpc("list_user_tasks", {
      p_username: currentUsername,
      p_board_id: currentBoardId
    });
    if (error) throw error;
    currentTasks = tasks;
    renderBoard(tasks);
  } finally {
    boardElement.setAttribute("aria-busy", "false");
  }
}

async function moveTask(taskId, columnId) {
  if (!taskId || !currentColumns.some((column) => column.id === columnId)) return;

  const { error } = await supabaseClient.rpc("move_user_task", {
    p_username: currentUsername,
    p_task_id: taskId,
    p_column_id: columnId
  });
  if (error) throw error;
  await loadTasks();
}

async function switchUsername(name) {
  const username = name.trim();
  if (!username) throw new Error("Enter a username.");

  const { error } = await supabaseClient.rpc("get_or_create_profile", {
    p_username: username
  });
  if (error) throw error;

  currentUsername = username;
  usernameInput.value = username;
  localStorage.setItem("task-board-username", username);
  currentBoardId = undefined;
  currentColumns = [];
  currentLabels = [];
  currentTasks = [];
  currentLabelFilterIds.clear();
  renderBoard([]);
  renderLabelFilter();
  boardSelect.disabled = true;
  updateActionButtons();
  await loadBoards();
}

async function initialize() {
  if (!isConfigured()) {
    showMessage("Run configure-supabase.ps1 to connect this page to your Supabase project.");
    boardElement.setAttribute("aria-busy", "false");
    return;
  }

  supabaseClient = createClient(supabaseConfig.url, supabaseConfig.anonKey);
  const { data: sessionData, error: sessionError } = await supabaseClient.auth.getSession();
  if (sessionError) throw sessionError;

  let session = sessionData.session;
  if (!session) {
    const { data, error } = await supabaseClient.auth.signInAnonymously();
    if (error) throw error;
    session = data.session;
  }
  if (!session) throw new Error("Supabase did not return an authenticated guest session.");

  const savedUsername = localStorage.getItem("task-board-username");
  if (savedUsername) {
    usernameInput.value = savedUsername;
    await switchUsername(savedUsername);
  } else {
    showMessage("Enter a username to see or create your boards.");
    boardElement.setAttribute("aria-busy", "false");
    updateActionButtons();
  }
}

document.querySelectorAll("[data-open-dialog]").forEach((button) => {
  button.addEventListener("click", () => {
    document.querySelector(`#${button.dataset.openDialog}`).showModal();
  });
});

document.querySelectorAll("dialog [data-close-dialog]").forEach((button) => {
  button.addEventListener("click", () => {
    const dialog = button.closest("dialog");
    dialog.querySelector("form").reset();
    dialog.close();
  });
});

boardSelect.addEventListener("change", async () => {
  currentBoardId = boardSelect.value;
  currentColumns = [];
  currentLabels = [];
  currentTasks = [];
  currentLabelFilterIds.clear();
  renderBoard([]);
  renderLabelFilter();
  try {
    await loadColumnsAndTasks();
    showMessage("");
  } catch (error) {
    showError("Could not load board", error);
  }
});

document.querySelector("#clear-label-filter").addEventListener("click", () => {
  currentLabelFilterIds.clear();
  renderLabelFilter();
  renderBoard(currentTasks);
});

taskLabelOptions.addEventListener("change", async (event) => {
  const checkbox = event.target;
  if (!(checkbox instanceof HTMLInputElement) || checkbox.type !== "checkbox") return;

  const labelIds = [...taskLabelOptions.querySelectorAll('input[type="checkbox"]:checked')]
    .map((input) => input.value);
  taskLabelOptions.disabled = true;
  try {
    await saveTaskLabels(labelIds);
    taskLabelFeedback.textContent = "Task labels updated.";
    showMessage("Task labels updated.");
  } catch (error) {
    showError("Could not update task labels", error);
    taskLabelFeedback.textContent = `Could not update task labels: ${error.message || "An unexpected error occurred."}`;
    renderTaskLabelOptions();
  }
});

async function saveTaskLabels(labelIds) {
  const { error } = await supabaseClient.rpc("set_user_task_labels", {
    p_username: currentUsername,
    p_task_id: selectedTaskId,
    p_label_ids: labelIds
  });
  if (error) throw error;

  for (const label of currentLabels) {
    label.task_ids = label.task_ids.filter((taskId) => taskId !== selectedTaskId);
    if (labelIds.includes(label.id)) label.task_ids.push(selectedTaskId);
  }
  renderLabelFilter();
  renderTaskLabelOptions();
  renderBoard(currentTasks);
}

document.querySelector("#show-create-label").addEventListener("click", () => {
  createLabelForm.hidden = false;
  document.querySelector("#new-label-title").focus();
});

createLabelForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  if (!currentBoardId || !currentUsername || !selectedTaskId) return;

  const title = new FormData(createLabelForm).get("title").trim();
  if (!title) return;

  const button = createLabelForm.querySelector('[type="submit"]');
  button.disabled = true;
  let labelCreated = false;
  try {
    const { data: labelId, error } = await supabaseClient.rpc("create_user_label", {
      p_username: currentUsername,
      p_board_id: currentBoardId,
      p_title: title
    });
    if (error) throw error;

    labelCreated = true;
    createLabelForm.reset();
    createLabelForm.hidden = true;
    await loadLabels();
    const labelIds = currentLabels
      .filter((label) => label.task_ids.includes(selectedTaskId))
      .map((label) => label.id);
    labelIds.push(labelId);
    await saveTaskLabels(labelIds);
    taskLabelFeedback.textContent = "Label created and added to the task.";
    showMessage("Label created and added to the task.");
  } catch (error) {
    const context = labelCreated
      ? "Label was created but could not be added to the task"
      : "Could not create label";
    showError(context, error);
    taskLabelFeedback.textContent = `${context}: ${error.message || "An unexpected error occurred."}`;
  } finally {
    button.disabled = false;
  }
});

usernameForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  if (!supabaseClient) {
    showMessage("Connect to Supabase before switching usernames.");
    return;
  }

  const name = new FormData(usernameForm).get("username").trim();
  if (!name) {
    showMessage("Enter a username.");
    return;
  }

  const button = usernameForm.querySelector("button");
  button.disabled = true;
  try {
    await switchUsername(name);
    showMessage(`Switched to username "${currentUsername}".`);
  } catch (error) {
    showError("Could not switch username", error);
  } finally {
    button.disabled = false;
  }
});

boardForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  if (!currentUsername) {
    showMessage("Enter a username before creating boards.");
    return;
  }

  const title = new FormData(boardForm).get("title").trim();
  if (!title) return;

  const button = boardForm.querySelector('[type="submit"]');
  button.disabled = true;
  try {
    const { data: boardId, error } = await supabaseClient.rpc("create_user_board", {
      p_username: currentUsername,
      p_title: title
    });
    if (error) throw error;
    boardForm.reset();
    document.querySelector("#board-dialog").close();
    await loadBoards(boardId);
    showMessage("Board created.");
  } catch (error) {
    showError("Could not create board", error);
  } finally {
    button.disabled = false;
  }
});

taskForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  if (!currentBoardId || !currentUsername) {
    showMessage("Enter a username and select a board before creating tasks.");
    return;
  }

  const formData = new FormData(taskForm);
  const button = taskForm.querySelector('[type="submit"]');
  button.disabled = true;
  try {
    const { error } = await supabaseClient.rpc("create_user_task", {
      p_username: currentUsername,
      p_board_id: currentBoardId,
      p_title: formData.get("title").trim(),
      p_description: formData.get("description").trim() || null,
      p_priority: formData.get("priority"),
      p_due_date: formData.get("due_date") || null
    });
    if (error) throw error;
    taskForm.reset();
    document.querySelector("#task-priority").value = "normal";
    document.querySelector("#task-dialog").close();
    await loadTasks();
    showMessage("Task created.");
  } catch (error) {
    showError("Could not create task", error);
  } finally {
    button.disabled = false;
  }
});

columnForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  if (!currentBoardId || !currentUsername) {
    showMessage("Enter a username and select a board before creating columns.");
    return;
  }

  const title = new FormData(columnForm).get("title").trim();
  if (!title) return;

  const button = columnForm.querySelector('[type="submit"]');
  button.disabled = true;
  try {
    const { error } = await supabaseClient.rpc("create_user_column", {
      p_username: currentUsername,
      p_board_id: currentBoardId,
      p_title: title
    });
    if (error) throw error;
    columnForm.reset();
    document.querySelector("#column-dialog").close();
    await loadColumnsAndTasks();
    showMessage("Column created.");
  } catch (error) {
    showError("Could not create column", error);
  } finally {
    button.disabled = false;
  }
});

initialize().catch((error) => {
  showError("Could not initialize the board", error);
  boardElement.setAttribute("aria-busy", "false");
});
