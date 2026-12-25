import { initializeApp } from "https://www.gstatic.com/firebasejs/11.6.0/firebase-app.js";
import { getAuth, signInWithEmailAndPassword, signOut, onAuthStateChanged }
  from "https://www.gstatic.com/firebasejs/11.6.0/firebase-auth.js";
import { getFirestore, collection, query, where, orderBy, limit, getDocs, addDoc, serverTimestamp }
  from "https://www.gstatic.com/firebasejs/11.6.0/firebase-firestore.js";

// Public web config (not a password). Security comes from Firestore rules.
const firebaseConfig = {
  apiKey: "AIzaSyDZdDzWhh1c54pKC46Ii1gsjj1HQQCXD6c",
  authDomain: "m24pizza-39d7a.firebaseapp.com",
  projectId: "m24pizza-39d7a",
  storageBucket: "m24pizza-39d7a.firebasestorage.app",
  messagingSenderId: "1063999150609",
  appId: "1:1063999150609:web:8123ad152e250a011eafb0",
  measurementId: "G-0CJSZQ2952"
};
const app = initializeApp(firebaseConfig);
const auth = getAuth(app);
const db = getFirestore(app);
const $ = id => document.getElementById(id);
const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
let menuItems = [];

function toast(msg) { const t = $("toast"); t.textContent = msg; t.classList.add("show"); setTimeout(() => t.classList.remove("show"), 3200); }
function clearErr(msg) {
  if (/permission|insufficient/i.test(msg)) return "Blocked by Firestore rules. Paste firestore.rules in Console, Firestore, Rules, Publish, then try again.";
  if (/auth\/invalid-credential|auth\/wrong-password|auth\/user-not-found/.test(msg)) return "Wrong email or password. Check both and try again.";
  if (/auth\/too-many-requests/.test(msg)) return "Too many login tries. Wait a few minutes, then try again.";
  if (/offline|network/i.test(msg)) return "No internet connection. Reconnect and try again.";
  return "Something went wrong: " + msg;
}

async function loadMenu() {
  $("menuErr").textContent = "";
  try {
    const snap = await getDocs(query(collection(db, "menuItems"), where("available", "==", true), limit(50)));
    menuItems = snap.docs.map(d => ({ id: d.id, ...d.data() }))
      .filter(i => typeof i.name === "string" && Number.isInteger(i.price) && i.price > 0);
    if (!menuItems.length) {
      $("menu").innerHTML = '<p class="muted">No menu items yet. In Firestore Console add collection <b>menuItems</b> with fields: name (string), price (number, e.g. 550), available (boolean true).</p>';
      $("item").innerHTML = "";
      return;
    }
    $("menu").innerHTML = menuItems.map(i =>
      `<div class="row"><span>${esc(i.name)}</span><span class="price">Rs ${i.price.toLocaleString()}</span></div>`).join("");
    $("item").innerHTML = menuItems.map((i, n) => `<option value="${n}">${esc(i.name)} - Rs ${i.price}</option>`).join("");
  } catch (e) {
    $("menu").innerHTML = "";
    $("menuErr").textContent = clearErr(e.message || String(e));
  }
}
$("reloadMenu").addEventListener("click", loadMenu);

$("place").addEventListener("click", async () => {
  $("orderErr").textContent = "";
  const item = menuItems[Number($("item").value)];
  const qty = Number($("qty").value), table = Number($("table").value);
  const name = $("name").value.trim();
  if (!item) { $("orderErr").textContent = "Add a menu item in Firestore first, then reload menu."; return; }
  if (!Number.isInteger(qty) || qty < 1 || qty > 20) { $("orderErr").textContent = "Quantity must be a whole number from 1 to 20."; return; }
  if (!Number.isInteger(table) || table < 1 || table > 20) { $("orderErr").textContent = "Table must be a whole number from 1 to 20."; return; }
  if (!name) { $("orderErr").textContent = "Enter your name."; return; }
  $("place").disabled = true;
  try {
    const ref = await addDoc(collection(db, "orders"), {
      branch: $("branch").value, table, type: "table", status: "waiting",
      paymentState: "unpaid",
      items: [{ name: item.name, price: item.price, qty }],
      total: item.price * qty,
      customerName: name.slice(0, 80), customerPhone: "", note: "TEST STAGING",
      clientRef: crypto.randomUUID().replaceAll("-", "") + crypto.randomUUID().replaceAll("-", ""),
      createdAt: serverTimestamp(), source: "firebase-staging"
    });
    toast("TEST order placed: " + ref.id.slice(0, 8));
  } catch (e) {
    $("orderErr").textContent = clearErr(e.message || String(e));
  } finally { $("place").disabled = false; }
});

$("login").addEventListener("click", async () => {
  $("authErr").textContent = "";
  try { await signInWithEmailAndPassword(auth, $("email").value.trim(), $("password").value); toast("Signed in"); }
  catch (e) { $("authErr").textContent = clearErr(e.code || e.message || String(e)); }
});
$("logout").addEventListener("click", () => signOut(auth));
onAuthStateChanged(auth, user => {
  $("authState").textContent = user
    ? "Signed in as " + user.email + ". Orders load only if a staff/" + user.uid + " document with role staff/owner exists."
    : "Not signed in. Accounts are created by the owner in Firebase Console. There is no sign-up here.";
  $("logout").hidden = $("loadOrders").hidden = !user;
  if (!user) $("orders").innerHTML = "";
});
$("loadOrders").addEventListener("click", async () => {
  $("authErr").textContent = "";
  try {
    const snap = await getDocs(query(collection(db, "orders"), orderBy("createdAt", "desc"), limit(20)));
    $("orders").innerHTML = snap.empty
      ? '<p class="muted">No orders yet.</p>'
      : snap.docs.map(d => { const o = d.data(); return `<div class="row"><span>${esc(o.customerName)} - Table ${esc(o.table)} - ${esc(o.status)}/${esc(o.paymentState)}</span><span class="price">Rs ${Number(o.total || 0).toLocaleString()}</span></div>`; }).join("");
  } catch (e) { $("authErr").textContent = clearErr(e.message || String(e)); }
});

loadMenu();
