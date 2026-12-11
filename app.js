const supabaseConfig = window.SUPABASE_CONFIG;

const statuses = ["todo", "in_progress", "in_review", "done"];
const statusMessage = document.querySelector("#status-message");
const boardElement = document.querySelector("#board");
const boardSelect = document.querySelector("#board-select");
const taskForm = document.querySelector("#task-form");
const boardForm = document.querySelector("#board-form");
const { createClient } = window.supabase;

let supabaseClient;
let currentUserId;
let currentBoardId;
let draggedTaskId;

function showMessage(message) {
  statusMessage.textContent = message;
}

function showError(context, error) {
  console.error(context, error);
  showMessage(`${context}: ${error.message || "An unexpected error occurred."}`);
}

function isConfigured() {
  return Boolean(supabaseConfig?.url && supabaseConfig?.anonKey);
}

function createTaskCard(task) {
  const card = document.createElement("article");
  card.className = "task-card";
  card.draggable = true;
  card.dataset.taskId = task.id;

  const title = document.createElement("h3");
  title.textContent = task.title;
  card.append(title);

  if (task.description) {
    const description = document.createElement("p");
    description.textContent = task.description;
    card.append(description);
  }

  const details = [];
  if (task.priority) details.push(`Priority: ${task.priority}`);
  if (task.due_date) details.push(`Due: ${task.due_date}`);
  if (task.assignee_id) details.push(`Assignee: ${task.assignee_id}`);
  if (details.length) {
    const metadata = document.createElement("p");
    metadata.textContent = details.join(" | ");
    card.append(metadata);
  }

  card.addEventListener("dragstart", (event) => {
    draggedTaskId = task.id;
    card.classList.add("is-dragging");
    event.dataTransfer.effectAllowed = "move";
    event.dataTransfer.setData("text/plain", task.id);
  });

  card.addEventListener("dragend", () => {
    draggedTaskId = undefined;
    card.classList.remove("is-dragging");
    document.querySelectorAll(".column.is-drop-target")
      .forEach((column) => column.classList.remove("is-drop-target"));
  });

  return card;
}

function renderTasks(tasks) {
  for (const status of statuses) {
    const taskList = document.querySelector(`[data-task-list="${status}"]`);
    taskList.replaceChildren(...tasks
      .filter((task) => task.status === status)
      .map(createTaskCard));
  }
}

async function loadBoards(preferredBoardId) {
  const { data: boards, error } = await supabaseClient
    .from("boards")
    .select("id, title")
    .eq("user_id", currentUserId)
    .order("created_at", { ascending: true });

  if (error) throw error;

  if (boards.length === 0) {
    const { data: board, error: createError } = await supabaseClient
      .from("boards")
      .insert({ title: "My Board", user_id: currentUserId })
      .select("id, title")
      .single();

    if (createError) throw createError;
    boards.push(board);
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
  boardSelect.value = currentBoardId;
  await loadTasks();
}

async function loadTasks() {
  boardElement.setAttribute("aria-busy", "true");
  try {
    const { data: tasks, error } = await supabaseClient
      .from("tasks")
      .select("id, title, description, status, priority, due_date, assignee_id")
      .eq("board_id", currentBoardId)
      .eq("user_id", currentUserId)
      .order("created_at", { ascending: true });

    if (error) throw error;
    renderTasks(tasks);
  } finally {
    boardElement.setAttribute("aria-busy", "false");
  }
}

async function moveTask(taskId, status) {
  if (!taskId || !statuses.includes(status)) return;

  const { error } = await supabaseClient
    .from("tasks")
    .update({ status })
    .eq("id", taskId)
    .eq("board_id", currentBoardId)
    .eq("user_id", currentUserId);

  if (error) throw error;
  await loadTasks();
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

  currentUserId = session.user.id;
  await loadBoards();
}

boardSelect.addEventListener("change", async () => {
  currentBoardId = boardSelect.value;
  try {
    await loadTasks();
    showMessage("");
  } catch (error) {
    showError("Could not load tasks", error);
  }
});

boardForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  if (!supabaseClient || !currentUserId) {
    showMessage("Connect to Supabase before creating boards.");
    return;
  }

  const title = new FormData(boardForm).get("title").trim();
  if (!title) return;

  const button = boardForm.querySelector("button");
  button.disabled = true;
  try {
    const { data: board, error } = await supabaseClient
      .from("boards")
      .insert({ title, user_id: currentUserId })
      .select("id")
      .single();
    if (error) throw error;
    boardForm.reset();
    await loadBoards(board.id);
    showMessage("Board created.");
  } catch (error) {
    showError("Could not create board", error);
  } finally {
    button.disabled = false;
  }
});

taskForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  if (!currentBoardId) {
    showMessage("Connect to Supabase before creating tasks.");
    return;
  }

  const formData = new FormData(taskForm);
  const assigneeId = formData.get("assignee_id").trim();
  const task = {
    title: formData.get("title").trim(),
    description: formData.get("description").trim() || null,
    priority: formData.get("priority"),
    due_date: formData.get("due_date") || null,
    assignee_id: assigneeId || null,
    status: "todo",
    board_id: currentBoardId,
    user_id: currentUserId
  };

  const button = taskForm.querySelector("button");
  button.disabled = true;
  try {
    const { error } = await supabaseClient.from("tasks").insert(task);
    if (error) throw error;
    taskForm.reset();
    document.querySelector("#task-priority").value = "normal";
    await loadTasks();
    showMessage("Task created.");
  } catch (error) {
    showError("Could not create task", error);
  } finally {
    button.disabled = false;
  }
});

document.querySelectorAll(".column").forEach((column) => {
  column.addEventListener("dragover", (event) => {
    event.preventDefault();
    event.dataTransfer.dropEffect = "move";
    column.classList.add("is-drop-target");
  });

  column.addEventListener("dragleave", (event) => {
    if (!column.contains(event.relatedTarget)) {
      column.classList.remove("is-drop-target");
    }
  });

  column.addEventListener("drop", async (event) => {
    event.preventDefault();
    column.classList.remove("is-drop-target");
    const taskId = event.dataTransfer.getData("text/plain") || draggedTaskId;
    try {
      await moveTask(taskId, column.dataset.status);
      showMessage("Task moved.");
    } catch (error) {
      showError("Could not move task", error);
    }
  });
});

initialize().catch((error) => {
  showError("Could not initialize the board", error);
  boardElement.setAttribute("aria-busy", "false");
});
