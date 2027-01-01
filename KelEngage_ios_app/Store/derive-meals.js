/* The meal plan and the grocery list (Kel, 2026-12-26): `planned_meals` (one document a meal) and `groceries` (one a food)
 * in the shared store. Engage web doesn't read them. Recipes, their calories and logging a meal are Engage web's own rules.
 * Nothing is deleted: a removed meal or food is marked removed. */
(function () {
  var UNITS = { cup: 'cup cups c', tbsp: 'tbsp tbsps tablespoon tablespoons tbs', tsp: 'tsp tsps teaspoon teaspoons', oz: 'oz ounce ounces', lb: 'lb lbs pound pounds', g: 'g gram grams', kg: 'kg', ml: 'ml', l: 'l liter liters',
    can: 'can cans', clove: 'clove cloves', bunch: 'bunch bunches', package: 'package packages pkg packet packets', jar: 'jar jars', slice: 'slice slices', stalk: 'stalk stalks', head: 'head heads', pinch: 'pinch pinches', sprig: 'sprig sprigs', bag: 'bag bags', stick: 'stick sticks', bottle: 'bottle bottles' };
  var WORD = {}; Object.keys(UNITS).forEach(function (u) { UNITS[u].split(' ').forEach(function (w) { WORD[w] = u; }); });
  // Amounts that add up: teaspoons, ounces, grams, milliliters.
  var BASE = { tsp: ['v', 1], tbsp: ['v', 3], cup: ['v', 48], oz: ['w', 1], lb: ['w', 16], g: ['g', 1], kg: ['g', 1000], ml: ['m', 1], l: ['m', 1000] };
  var SHOW = { v: [['cup', 48, 0.25], ['tbsp', 3, 1], ['tsp', 1, 0]], w: [['lb', 16, 1], ['oz', 1, 0]], g: [['kg', 1000, 1], ['g', 1, 0]], m: [['l', 1000, 1], ['ml', 1, 0]] };
  var PREP = /\b(fresh|freshly|chopped|diced|minced|sliced|peeled|cubed|large|medium|small|finely|roughly|thinly|divided|optional|softened|melted|cooked|boneless|skinless)\b/gi;
  var BASIC = /^(salt|kosher salt|sea salt|pepper|black pepper|ground black pepper|salt and pepper|water|cooking spray|ice)$/;

  function keyOf(name) {
    var w = name.toLowerCase().split(' '), l = w[w.length - 1];
    if (/ies$/.test(l) && l.length > 4) l = l.slice(0, -3) + 'y'; else if (/(oes|shes|ches)$/.test(l)) l = l.slice(0, -2); else if (/s$/.test(l) && !/(ss|us)$/.test(l) && l.length > 3) l = l.slice(0, -1);
    w[w.length - 1] = l; return w.join(' ');
  }
  /** "1 (15 oz) can black beans, drained" → {name: 'black beans', key, n: 1, u: 'can'}; n is null with no amount. */
  function food(line, NA) {
    var t = String(line || '').replace(/^[\s•*–-]+/, '').replace(/\s+/g, ' ').trim(), n = null, u = '', rest = t;
    if (/^(\d|\.\d|[¼½¾⅓⅔])/.test(t)) {
      var q = NA.splitQty(t), range; n = q.qty; rest = q.unit;
      if ((range = /^(?:-|–|to )\s*(.+)$/.exec(rest)) && /^(\d|[¼½¾⅓⅔])/.test(range[1])) { q = NA.splitQty(range[1]); n = Math.max(n, q.qty); rest = q.unit; }
      rest = rest.replace(/^-inch\s+(piece\s+)?/i, '').replace(/^-(?=[A-Za-z])/, '').replace(/^\([^)]*\)\s*/, '').replace(/^(large|medium|small|heaping)\s+(?=\S)/i, '');
      var m = /^([A-Za-z]+)\.?(?:\s+|$)(.*)$/.exec(rest), unit = m && WORD[m[1].toLowerCase()];
      if (unit && m[2]) { u = unit; rest = m[2]; }
    }
    var name = rest.replace(/\([^)]*\)/g, ' ').split(/,| - | or /)[0].replace(/^of\s+/i, '').replace(/\bto taste\b/i, '').replace(PREP, ' ').replace(/\s+/g, ' ').trim();
    if (!name) name = rest.trim() || t;
    return { name: name.slice(0, 120), key: keyOf(name).slice(0, 120), n: n, u: u };
  }
  function add(list, n, u) {
    if (!(n > 0)) return list;
    var same = list.filter(function (a) { return a.u === u || (BASE[u] && BASE[a.u] && BASE[u][0] === BASE[a.u][0]); })[0];
    if (!same) return list.concat([{ n: n, u: u }]);
    var sum = same.u === u ? { n: same.n + n, u: u } : { n: (same.n * BASE[same.u][1] + n * BASE[u][1]) / BASE[same.u][1], u: same.u };
    return list.map(function (a) { return a === same ? sum : a; });
  }
  function words(list, NA) {
    return (list || []).map(function (a) {
      var n = a.n, u = a.u;
      if (BASE[u]) { var all = n * BASE[u][1], s = SHOW[BASE[u][0]].filter(function (x) { return all / x[1] >= x[2] - 0.001; })[0]; n = all / s[1]; u = s[0];
        // Enough to buy: up to the next quarter cup, or half spoon or ounce.
        var step = { cup: 0.25, lb: 0.25, tbsp: 0.5, tsp: 0.25, oz: 0.5 }[u]; if (step) n = Math.ceil(n / step - 0.01) * step; }
      var t = Math.abs(n - 1) < 0.001 ? '1' : NA.scaleIngredient('1', n), plural = /^(cup|can|clove|package|jar|slice|stalk|head|sprig|bag|stick|bottle)$/.test(u) ? 's' : /^(bunch|pinch)$/.test(u) ? 'es' : '';
      return (t + ' ' + u + (n > 1.001 ? plural : '')).trim();
    }).join(' + ');
  }
  /** How much to buy, for working out how many packages: ounces, fluid ounces, packages or pieces; null when it can't tell. */
  function toBuy(list) {
    var a = (list || []).length === 1 ? list[0] : null, b = a && BASE[a.u];
    if (!a) return null;
    if (b) return b[0] === 'w' ? { n: a.n * b[1], u: 'oz' } : b[0] === 'g' ? { n: a.n * b[1] / 28.35, u: 'oz' } : b[0] === 'v' ? { n: a.n * b[1] / 6, u: 'fl oz' } : { n: a.n * b[1] / 29.57, u: 'fl oz' };
    return /^(can|bunch|package|jar|head|bag|bottle)$/.test(a.u) ? { n: a.n, u: 'pack' } : a.u ? null : { n: a.n, u: 'each' };
  }
  function rows(S, coll) { return (S[coll] || []).filter(function (x) { return x && !x.removed; }); }
  function meal(S, id) { var m = rows(S, 'planned_meals').filter(function (x) { return x.id === id; })[0]; if (!m) throw new Error('That meal isn’t in the plan anymore.'); return m; }
  function thing(S, id) { var g = rows(S, 'groceries').filter(function (x) { return x.id === id; })[0]; if (!g) throw new Error('That isn’t on the grocery list anymore.'); return g; }
  function recipe(S, NA, id) { var r = id ? NA.findRecipe(S, id) : null; return r && !r.archived && !r.deleted ? r : null; }
  /** The entry it was logged as, while that's still there. */
  function logged(S, m) { return !!m.logged && (S.entries || []).some(function (e) { return e && e.id === m.logged && !e.deleted; }); }
  function amount(v, what, max) { var n = Number(v); if (!(n > 0 && n <= max)) throw new Error('Pick how many ' + what + '.'); return Math.round(n * 2) / 2; }
  function dayOk(d, NA) { if (!/^\d{4}-\d{2}-\d{2}$/.test(d || '') || NA.addDays(d, 0) !== d) throw new Error('Pick a day.'); return d; }
  function byDay(a, b) { return a.date === b.date ? (a.created < b.created ? -1 : 1) : a.date < b.date ? -1 : 1; }

  /** Today and the next six days, and meals of the last three days still to log. */
  KEPhone.mealPlan = function (S, today) {
    var NA = globalThis.NA, hs = NA.healthSettings(S.meta), all = rows(S, 'planned_meals').sort(byDay);
    function row(m) {
      var r = recipe(S, NA, m.recipe_id), ps = r && r.per_serving || {};
      return { id: m.id, date: m.date, name: r ? r.name || m.name : m.name, recipe_id: r ? r.id : null, calories: r ? Math.round(Number(ps.calories) || 0) : null, protein: r ? Math.round(Number(ps.protein) || 0) : null,
        make: m.make || 1, eat: m.eat || 1, logged: logged(S, m), shopped: !!m.shopped };
    }
    var days = [];
    for (var i = 0; i < 7; i++) {
      var d = NA.addDays(today, i), ms = all.filter(function (m) { return m.date === d; }).map(row);
      days.push({ day: d, meals: ms, calories: Math.round(ms.reduce(function (n, m) { return n + (m.calories || 0) * m.eat; }, 0)) });
    }
    return { target: hs ? hs.dailyCalorieTarget : null, days: days,
      earlier: all.filter(function (m) { return m.date < today && m.date >= NA.addDays(today, -3); }).map(row).filter(function (m) { return m.recipe_id && !m.logged; }),
      later: all.filter(function (m) { return m.date > NA.addDays(today, 6); }).map(row),
      to_shop: unshopped(S, NA, today).length, groceries: rows(S, 'groceries').filter(function (g) { return !g.checked; }).length };
  };
  BODY.meal_plan_add = function (S, today, a, NA) {
    var d = a.data, r = d.recipe_id ? recipe(S, NA, d.recipe_id) : null, name = String(r ? r.name : d.name || '').trim().slice(0, 200);
    if (d.recipe_id && !r) throw new Error('That recipe is gone.');
    if (!name) throw new Error('Say what the meal is.');
    return { ops: [NA.put('planned_meals', a.id, doc(a.id, dayOk(d.date, NA), name, r && r.id, d, a.now))], note: 'Added to the plan' };
  };
  function doc(id, date, name, recipe, d, now) {
    return { id: id, created: now, updated: now, date: date, name: name, recipe_id: recipe || null, make: amount(d.make, 'servings to make', 40), eat: amount(d.eat, 'servings you’ll eat', 10), shopped: false, logged: null, removed: false };
  }
  BODY.meal_plan_edit = function (S, today, a, NA) {
    var m = meal(S, a.id), d = a.data;
    return { ops: [NA.upd('planned_meals', m.id, { date: dayOk(d.date, NA), make: amount(d.make, 'servings to make', 40), eat: amount(d.eat, 'servings you’ll eat', 10), updated: a.now })], note: 'Meal changed' };
  };
  BODY.meal_plan_remove = function (S, today, a, NA) { return { ops: [NA.upd('planned_meals', meal(S, a.id).id, { removed: true, updated: a.now })], note: 'Taken off the plan' }; };
  /** Logged on its own day, by the recipe's own Log to Meals. */
  BODY.meal_plan_log = function (S, today, a, NA, KH) {
    var m = meal(S, a.id), r = recipe(S, NA, m.recipe_id), k = m.eat || 1;
    if (!r) throw new Error('That recipe is gone, so its calories aren’t known. Log it as a meal instead.');
    if (logged(S, m)) return { ops: [], note: 'Already logged' };
    if (m.date > today) throw new Error('That’s planned for later. Log it on the day.');
    var data = { date: m.date, servings: k };
    if (NA.hasItems(r)) data.items = NA.cleanItems(r.items).map(function (it) { return Object.assign({}, it, { qty: Math.round(it.qty * k * 100) / 100 }); });
    var ops = BODY.recipe_log(S, today, Object.assign({}, a, { id: r.id, data: data }), NA, KH).ops;
    return { ops: ops.concat([NA.upd('planned_meals', m.id, { logged: a.new_id, updated: a.now })]), note: 'Logged to meals' };
  };

  // ---------- planned by Claude ----------
  /** What the request carries, for arg's days: a serving's size, recipe names and what's already planned. No meals eaten. */
  KEPhone.mealsAsk = function (S, today, arg) {
    var NA = globalThis.NA, days = JSON.parse(arg);
    return { aim: Math.max(100, Math.min(3000, Math.round(NA.mealAim(S.meta, 0)))), recipes: NA.recipesList(S, '').filter(function (r) { return r.name; }).slice(0, 60).map(function (r) { return { id: r.id, name: r.name.slice(0, 200) }; }),
      planned: rows(S, 'planned_meals').filter(function (m) { return m.date >= today && days.indexOf(m.date) < 0; }).sort(byDay).slice(0, 14).map(function (m) { return m.name.slice(0, 200); }) };
  };
  /** Each dinner as it would be saved, checked as Engage web checks a recipe; ones that don't fit are left out. */
  function drafted(S, today, meals) {
    var NA = globalThis.NA;
    return (meals || []).map(function (m) {
      var r = m.recipe_id ? recipe(S, NA, m.recipe_id) : null, form = null;
      if (!r && m.recipe) { r = NA.checkRecipe(m.recipe); form = r ? KEPhone.recipeDraft(S, today, JSON.stringify(m.recipe)) : null; }
      if (!r || !/^\d{4}-\d{2}-\d{2}$/.test(m.day || '')) return null;
      var ps = r.per_serving || {};
      return { day: m.day, name: r.name, recipe_id: form ? null : r.id, form: form, calories: Math.round(Number(ps.calories) || 0), protein: Math.round(Number(ps.protein) || 0), ingredients: r.ingredients || [], steps: r.steps || [] };
    }).filter(Boolean).sort(function (a, b) { return a.day < b.day ? -1 : 1; });
  }
  KEPhone.mealsPreview = function (S, today, arg) { return drafted(S, today, JSON.parse(arg)); };
  BODY.meal_plan_draft = function (S, today, a, NA) {
    var ops = [], d = a.data, made = d.meals.map(function (m, i) {
      var id = m.recipe_id;
      if (m.form) { id = a.id + '-r' + i; ops = ops.concat(NA.addRecipe(S, m.form, a.now, id, 'ai')); }
      else if (!recipe(S, NA, id)) throw new Error('“' + m.name + '” isn’t in your recipes anymore. Untick it and save the rest.');
      return NA.put('planned_meals', a.id + '-' + i, doc(a.id + '-' + i, dayOk(m.day, NA), m.name, id, d, a.now));
    });
    if (!made.length) throw new Error('Pick at least one dinner.');
    return { ops: ops.concat(made), note: made.length === 1 ? '1 dinner planned' : made.length + ' dinners planned' };
  };

  // ---------- the grocery list ----------
  function unshopped(S, NA, today) { return rows(S, 'planned_meals').filter(function (m) { return !m.shopped && m.date >= today && recipe(S, NA, m.recipe_id); }).sort(byDay); }
  /** Every ingredient of these meals, scaled to what's being made and added up by food. */
  function needed(S, NA, meals) {
    var by = {}, order = [];
    meals.forEach(function (m) {
      var r = recipe(S, NA, m.recipe_id), k = (m.make || 1) / (Number(r.servings) > 0 ? Number(r.servings) : 1);
      (r.ingredients || []).forEach(function (line) {
        var f = food(line, NA); if (!f.key) return;
        if (!by[f.key]) { by[f.key] = { key: f.key, name: f.name, amounts: [], meals: [] }; order.push(f.key); }
        by[f.key].amounts = add(by[f.key].amounts, f.n === null ? 0 : f.n * k, f.u);
        if (by[f.key].meals.indexOf(r.name) < 0) by[f.key].meals.push(r.name);
      });
    });
    return order.map(function (k) { return by[k]; });
  }
  KEPhone.toShop = function (S, today) {
    var NA = globalThis.NA, meals = unshopped(S, NA, today), open = {};
    rows(S, 'groceries').forEach(function (g) { if (!g.checked) open[g.key] = 1; });
    return { meals: meals.map(function (m) { return m.id; }), items: needed(S, NA, meals).map(function (x) { return { id: x.key, name: x.name, amount: words(x.amounts, NA), meals: x.meals.length > 2 ? 'For ' + x.meals.length + ' meals' : x.meals.join(', '), basic: BASIC.test(x.key), on_list: !!open[x.key] }; }) };
  };
  BODY.grocery_from_plan = function (S, today, a, NA) {
    var d = a.data, want = unshopped(S, NA, today).filter(function (m) { return d.meals.indexOf(m.id) >= 0; }), n = 0;
    if (want.length !== d.meals.length) throw new Error('The plan changed after you opened this. Close it and open it again.');
    var ops = needed(S, NA, want).filter(function (x) { return d.items.indexOf(x.key) >= 0; }).map(function (x) {
      var g = rows(S, 'groceries').filter(function (y) { return !y.checked && y.key === x.key; })[0]; n++;
      if (g) return NA.upd('groceries', g.id, { amounts: x.amounts.reduce(function (l, y) { return add(l, y.n, y.u); }, g.amounts || []), meals: (g.meals || []).concat(x.meals.filter(function (y) { return (g.meals || []).indexOf(y) < 0; })), updated: a.now });
      return NA.put('groceries', a.id + '-' + n, { id: a.id + '-' + n, created: a.now, updated: a.now, name: x.name, key: x.key, amounts: x.amounts, meals: x.meals, checked: false, cart: null, removed: false });
    }).concat(want.map(function (m) { return NA.upd('planned_meals', m.id, { shopped: true, updated: a.now }); }));
    if (ops.length > 100) throw new Error('That’s too much for one go. Take a few things off and add them after.');
    return { ops: ops, note: n + (n === 1 ? ' thing' : ' things') + ' on the grocery list' };
  };
  /* High first, then Kel's own order; what was never moved follows by name. */
  function groceryOrder(S) {
    var at = function (g) { return typeof g.order === 'number' ? g.order : 1e9; };
    return KEPhone.byPriority(rows(S, 'groceries').sort(function (a, b) { return at(a) - at(b) || (a.name.toLowerCase() < b.name.toLowerCase() ? -1 : 1); }), priorityOf);
  }
  function priorityOf(g) { return g.priority === 'high' || g.priority === 'low' ? g.priority : ''; }
  function level(v) { if (v !== 'high' && v !== 'low' && v !== '') throw new Error('Pick High, Normal or Low.'); return v || null; }
  function said(p) { return (p === 'high' ? 'High' : p === 'low' ? 'Low' : 'Normal') + ' priority'; }
  BODY.grocery_priority = function (S, today, a, NA) {
    if (priorityOf(thing(S, a.id)) === a.data.priority) return { ops: [], note: '' };
    return { ops: [NA.upd('groceries', a.id, { priority: level(a.data.priority), updated: a.now })], note: said(a.data.priority) };
  };
  BODY.grocery_order = function (S, today, a, NA) {
    var left = groceryOrder(S).filter(function (g) { return !g.checked; }).map(function (g) { return g.id; }), ids = a.data.ids;
    if (JSON.stringify(left) !== JSON.stringify(a.data.was) || JSON.stringify(ids.slice().sort()) !== JSON.stringify(left.slice().sort())) throw new Error('Your list changed while you moved it. Try again.');
    var moved = a.id && priorityOf(thing(S, a.id)) !== a.data.priority, ops = [];
    ids.forEach(function (id, k) {
      var d = {}; if (thing(S, id).order !== k + 1) d.order = k + 1;
      if (moved && id === a.id) d.priority = level(a.data.priority);
      if (Object.keys(d).length) { d.updated = a.now; ops.push(NA.upd('groceries', id, d)); }
    });
    return { ops: ops, note: moved ? 'Moved · ' + said(a.data.priority) : 'Order saved' };
  };
  KEPhone.groceries = function (S) {
    var NA = globalThis.NA, list = groceryOrder(S);
    return { items: list.map(function (g) { return { id: g.id, name: g.name, key: g.key, amount: words(g.amounts, NA), buy: toBuy(g.amounts), meals: (g.meals || []).length > 2 ? 'For ' + g.meals.length + ' meals' : (g.meals || []).join(', '), checked: !!g.checked, priority: priorityOf(g), in_cart: !!g.cart }; }) };
  };
  BODY.grocery_add = function (S, today, a, NA) {
    var f = food(a.data.text, NA); if (!String(a.data.text || '').trim()) throw new Error('Type what to buy.');
    return { ops: [NA.put('groceries', a.id, { id: a.id, created: a.now, updated: a.now, name: f.name, key: f.key, amounts: add([], f.n === null ? 0 : f.n, f.u), meals: [], checked: false, cart: null, removed: false })], note: 'Added' };
  };
  BODY.grocery_check = function (S, today, a, NA) { return { ops: [NA.upd('groceries', thing(S, a.id).id, { checked: a.data.done === true, updated: a.now })], note: a.data.done ? 'Got it' : 'Back on the list' }; };
  BODY.grocery_remove = function (S, today, a, NA) { return { ops: [NA.upd('groceries', thing(S, a.id).id, { removed: true, updated: a.now })], note: 'Taken off the list' }; };
  BODY.grocery_clear = function (S, today, a, NA) {
    var got = rows(S, 'groceries').filter(function (g) { return g.checked; }).slice(0, 100);
    return { ops: got.map(function (g) { return NA.upd('groceries', g.id, { removed: true, updated: a.now }); }), note: got.length ? 'Cleared' : '' };
  };
  /** Kroger took these: ticked off, and marked as in the cart. */
  BODY.grocery_cart = function (S, today, a, NA) {
    return { ops: rows(S, 'groceries').filter(function (g) { return a.data.ids.indexOf(g.id) >= 0; }).map(function (g) { return NA.upd('groceries', g.id, { checked: true, cart: a.now, updated: a.now }); }), note: 'In your Kroger cart' };
  };
})();
