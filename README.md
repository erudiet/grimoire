<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/art/grimoire-night.png">
  <img src="docs/art/grimoire-day.png" width="100%" alt="Grimoire — entity component system">
</picture>

**Grimoire** lets you write one movement rule for a whole pack of wolves.
Stun one wolf and the rule skips it while the others close in. When the stun
wears off, the wolf joins the chase again.

Grimoire is an entity component system (ECS) for [Blood](https://github.com/anomalyco/blood).
Your world is a struct. Each rule is a function. You call them in the order
you want, with no scheduler or registry to set up.

An archetype ECS keeps a table for each combination of components. Grimoire gives
each component its own store. A wolf keeps the same row number across stores
for as long as it lives. Adding the `stunned` tag sets a bit. Its position,
velocity and health stay where they are.

[Get started](#get-started) · [Choose a store](#choose-a-store) · [Write a system](#write-a-system) · [Save and undo](#save-and-undo) · [Threads](#threads) · [Speed](#speed) · [Example games](#example-games)

## Get started

You need Blood 0.0.28. Make a new game and add Grimoire to it.

```sh
blood new hello
cd hello
blood pkg add github:erudiet/grimoire@v0.7.0 --path pkg/grimoire
```

Put this program in `main.blood`. It gives three entities a position and a velocity.
Each step, `drift` adds velocity to position. After ten steps the program prints their
x coordinates. In a game with another name, use that name after `namespace`.

```blood
namespace hello

@derive(Copy, Default) pub struct Vec2 { pub x: f32 = 0.0, pub y: f32 = 0.0 }

@derive(grimoire.Store, Default)
pub struct World {
    pub ents: grimoire.Entities
    pub pos: grimoire.Paged<Vec2>
    pub vel: grimoire.Paged<Vec2>
}

pub fn drift(mut pos: grimoire.Paged<Vec2>, vel: grimoire.Paged<Vec2>) {
    grimoire.each2(mut pos, vel) { _r, mut p, v => p.x += v.x; p.y += v.y }
}

pub fn main() needs { std.sys.Stdio } fails { std.sys.IoError } {
    let w: World = Default.default()
    for i in 0..3u64 {
        let r = w.ents.spawn()
        w.pos.put(r, Vec2 {})
        w.vel.put(r, Vec2 { x: i.to_f32() })
    }
    for _ in 0..10 { drift(mut w.pos, w.vel) }
    let at = grimoire.Cursor.new()
    while at.next(w.pos) is .Some(r) { std.sys.Stdio.write_out("${w.pos.get(r).x}\n")? }
}
```

Start it with `blood run`. The first entity stays put.

```text
0.0
10.0
20.0
```

For the examples that follow, add [the grid](#find-nearby-entities) as well.

```sh
blood pkg add github:erudiet/grimoire@v0.7.0 --path pkg/grimoire_grid
```

## Build a world

A wolf is an **entity**. Its position, velocity and health are **components**.
Give each component a field in your world. You can group related stores in a struct
of their own, as `Combat` does here.

```blood
namespace game

@derive(Copy, Default) pub struct Vec2 { pub x: f32 = 0.0, pub y: f32 = 0.0 }

@derive(grimoire.Store, Default)
pub struct Combat {
    pub health: grimoire.Paged<u32>
    pub stunned: grimoire.Tag
}

@derive(grimoire.Store, Default)
pub struct World {
    pub ents: grimoire.Entities
    pub pos: grimoire.Paged<Vec2>
    pub vel: grimoire.Paged<Vec2>
    pub combat: Combat
}

pub fn spawn_wolf(mut w: World, at: Vec2) -> grimoire.Entity {
    let r = w.ents.spawn()
    w.pos.put(r, at)
    w.vel.put(r, Vec2 { x: 1.0 })
    w.combat.health.put(r, 40)
    w.ents.id(r)
}
```

## Choose a store

Start with `Paged` for values and `Tag` for yes or no.

| Store | What it holds | In a game |
| --- | --- | --- |
| `Paged<T>` | A value per entity, in pages | Where is each wolf? |
| `Packed<T>` | Large or rare components, stored side by side | What's in each chest? |
| `Tag` | One bit per row | Which wolves are stunned? |
| `Res<T>` | One value for the whole world | What day is it? |
| [`Tracked<T>`](#track-changes) | A value and its last write number | Which health bars need redrawing? |
| [`Links<T, R>`](#link-entities) | A value for each link between entities | Who's angry at whom, and how much? |
| [`Timer`](#time-events-and-chance) | A deadline per entity | When does the stun wear off? |
| [`Queue<T>`](#time-events-and-chance) | Events in the order you send them | Which blows landed this step? |
| `Index<K>` | A unique key of your choice per entity | Which door is the north gate? |
| [`Grid`](#find-nearby-entities) | Positions on layers, in `grimoire_grid` | Who can hear a shout on this floor? |

The `each` and `scan` functions go over `Paged` stores. Every other store in the table
that belongs to entities can be used in a filter or with a `Cursor`. For a `Tracked`
store, `rows()` gives you the values as a `Paged` store to read. `grimoire.clear` empties
a store of any kind.

## Write a system

A **system** is a function that works on a set of components. Pass it the stores it
needs. Blood only lets it write to the ones you mark `mut`.

Here the movement system reads velocity and changes position. The filter
`~stunned.bits(i)` leaves out the stunned wolves.

```blood
/// Move entities that have both position and velocity, unless they're stunned.
pub fn drift(mut pos: grimoire.Paged<Vec2>, vel: grimoire.Paged<Vec2>, stunned: grimoire.Tag) {
    grimoire.each2_where(mut pos, vel, { i => ~stunned.bits(i) }) { _r, mut p, v => p.x += v.x; p.y += v.y }
}
```

The filter covers 64 rows at a time, one bit per row. Combine filters with `&`
for "and", `|` for "or" and `& ~` for "without".

### Spawn and despawn during a loop

When a wolf dies, leave a gravestone where it fell. That means removing one
entity and creating another. The `each` functions borrow their stores for the
whole loop. A `Cursor` releases them between calls, so you can change the world
inside the loop. Give `despawn` the whole world, so that no store keeps anything of the
entity.

```blood
pub fn bury(mut w: World) {
    let at = grimoire.Cursor.new()
    while at.next2(w.combat.health, w.pos) is .Some(r) {
        if w.combat.health.at(r) == 0 {
            let here = w.pos.get(r)
            grimoire.despawn(mut w, r)
            let stone = w.ents.spawn()
            w.pos.put(stone, here)
        }
    }
}

pub fn step(mut w: World) {
    drift(mut w.pos, w.vel, w.combat.stunned)
    bury(mut w)
}
```

`next2` visits rows with both health and position, in row order. It picks up new
matches ahead of the cursor and skips rows that no longer match. The stone has
a position but no health, so `bury` leaves it alone.

You decide when each system runs. In `step`, movement comes before burial.

### Start a new level

`despawn_everybody` empties the world and keeps its memory for the next level. A `Res` such as the
score stays, and so does a `Queue`. An `Entity` from the old level finds nobody, which wouldn't be
so with a new `World`.

```blood
pub fn next_level(mut w: World) {
    grimoire.despawn_everybody(mut w)
    // The last level may have been a lot bigger.
    if grimoire.memory(w) > 64 << 20 { grimoire.compact(mut w) }
}
```

`memory` says how many bytes a world has allocated, or a single store if you give it one.
It leaves out what your values own themselves, such as long text. `compact` gives back what
nobody needs. Everybody keeps their row and a digest stays the same, but it goes over the
whole world, so don't call it in every step.

### Remember a target

An arrow is in flight when the wolf dies. By the time it lands, the gravestone
may have taken the wolf's row.

Keep an `Entity` for the target. Call `find` when you need a `Row` to access its
components. If the wolf is gone, `find` returns `.None`, even if the row is in use again.

```blood
pub fn hurt(mut w: World, target: grimoire.Entity, by: u32) {
    if w.ents.find(target) is .Some(r) {
        let _ = w.combat.health.edit(r) { mut h => h = h.saturating_sub(by) }
    }
}
```

Use a `Row` only while you know the entity is still alive. A row can change hands
in the same step. Anything you write to a free row goes to whoever is born there next.

## Link entities

A monster can be angry at several players. Give each player a score on a link
from the monster. Use `each_from` to see who the monster is angry at, or `each_to`
to find all the monsters angry at one player.

```blood
@derive(Copy, Default) pub struct Blow { pub on: grimoire.Entity = grimoire.NOBODY, pub harm: u32 = 0 }
pub const CRIT: u64 = 1

@derive(grimoire.Store, Default)
pub struct Arena {
    pub ents: grimoire.Entities
    pub health: grimoire.Tracked<u32>
    pub anger: grimoire.Links<u32, grimoire.Loose>
    pub worn_by: grimoire.Links<(), grimoire.Bound>
    pub stun_ends: grimoire.Timer
    pub stunned: grimoire.Tag
    pub blows: grimoire.Queue<Blow>
    pub names: grimoire.Index<str>
    pub places: grimoire_grid.Grid
}

/// Pick the target with the highest positive anger score.
pub fn foe(anger: grimoire.Links<u32, grimoire.Loose>, monster: grimoire.Row) -> Option<grimoire.Row> {
    let worst: u32 = 0
    let who: Option<grimoire.Row> = .None
    anger.each_from(monster) { r, much => if much > worst { worst = much; who = .Some(r) } }
    who
}
```

Despawning either end removes the link. The rule on the link decides what
happens to the source when the target goes away.

- With `Loose`, the monster survives the loss of its target.
- With `Bound`, the source goes too. In `worn_by`, a suit of armour disappears with its wearer.

### Ride along

A rider sits on a wolf and holds a banner. When the wolf moves, both have to come along.
Link each to what carries it, and let the link hold the offset. `each_below` then visits everybody
the wolf carries, however deep. Parents come first, so the rider is in place before the banner is.

```blood
/// Put everybody in place who is carried, starting from those who carry somebody and aren't carried themselves.
pub fn ride_along(mut pos: grimoire.Paged<Vec2>, carried_by: grimoire.Links<Vec2, grimoire.Loose>) {
    let at = grimoire.Cursor.new()
    while (at.step(carried_by.targets().words()) { i => carried_by.targets().bits(i) & ~carried_by.bits(i) }) is .Some(top) {
        carried_by.each_below(top) { who, offset =>
            let up = pos.get(who.parent)
            pos.put(who.row, Vec2 { x: up.x + offset.x, y: up.y + offset.y })
        }
    }
}
```

Link them with `set_below`. It returns `false` when the wolf would end up riding its own rider.

## Time, events and chance

A blow lands. It might do double damage. Either way, it stuns the target for
20 steps. Another blow resets the timer.

```blood
pub fn wake(mut w: Arena, now: u64) {
    let at = grimoire.Cursor.new()
    while at.next_due(mut w.stun_ends, now) is .Some(r) { let _ = w.stunned.drop(r) }
}

pub fn land_blows(mut w: Arena, seed: u64, now: u64) {
    let read: grimoire.Reader = Default.default()
    while read.next(w.blows) is .Some(b) {
        let .Some(r) = w.ents.find(b.on) else { continue }
        let luck = grimoire.chance(seed, b.on, now, CRIT)
        let harm = if luck.below(100) < 5 { b.harm * 2 } else { b.harm }
        let _ = w.health.edit(r) { mut h => h = h.saturating_sub(harm) }
        let _ = w.stunned.put(r)
        w.stun_ends.put(r, now + 20)
    }
    w.blows.clear()
}
```

- **Events.** Each `Reader` keeps its own place in the queue. Clear the queue
  after all readers have finished, or they'll miss unread events.
- **Timers.** Use steps, turns or any clock that only moves forwards. `next_due`
  removes each timer as it fires, so you can set it again in the loop.
- **Chance.** Give each kind of roll its own number, such as `CRIT`. A roll for
  loot then leaves the critical hit roll alone. Here, blows to the same target
  in the same step get the same roll.
- **Roll by name.** Which `Entity` somebody gets depends on who came and went
  before. If one more rat in a far corner mustn't change anybody's luck, roll by
  something that stays the same, such as a player's number or a den and a count:
  `grimoire.chance(seed, ("rat-den", 3u64), now, CRIT)`. Your own type works too
  if it derives `Eq`, `Hash` and `grimoire.Data`.

## Track changes

Which health bars need redrawing? Keep a `Watcher` beside the bars. Each time you go
through its news, it tells you who has a health value now, whose value changed, and who lost
theirs or despawned. It names them, so the right bar goes even when another entity has taken the row.

```blood
/// Bring the health bars up to date.
pub fn update_bars(w: Arena, mut watcher: grimoire.Watcher, mut bars: Map<grimoire.Entity, u32>) {
    while watcher.next(w.ents, w.health) is .Some(news) {
        match news {
            .Came { who, row } | .Changed { who, row } => { let _ = bars.put(who, w.health.get(row)) },
            .Went { who } => { let _ = bars.remove(who) },
        }
    }
}
```

Each screen or player can have a watcher of its own.

If you only need the changes, ask the store itself. A `Tracked` store gives each write a
number. Pass the number `news` returned last time to get just the health values written
since then.

```blood
/// Append health updates since `seen` and return the number to use next time.
pub fn news(w: Arena, seen: u64, mut out: Vec<(grimoire.Entity, u32)>) -> u64 {
    let at = grimoire.Cursor.new()
    while (at.step(w.health.words()) { i => w.health.changed(i, seen) }) is .Some(r) { out.push((w.ents.id(r), w.health.get(r))) }
    w.health.now()
}
```

`lost` finds rows where a value was removed and hasn't been replaced. It can't say whose
it was. A `Watcher` can.

## Find nearby entities

`Grid` uses whole numbers for coordinates. You decide whether a unit is a tile,
a metre or a pixel. Give each floor a layer and choose which layers to search.

Here a shout reaches 12 units along each axis on the speaker's floor. The search
covers a square and includes the speaker.

```blood
pub fn shout(w: Arena, from: grimoire.Row, mut heard: Vec<grimoire.Row>) {
    heard.clear()
    if w.places.get(from) is .Some(here) { w.places.around([here.layer], here, 12, mut heard) }
}
```

## Save and undo

Take a snapshot before a player gives an order. To undo the order, load the
snapshot. You can load it again to try a different move, or write its bytes to a file.

Derive `grimoire.Save` on your world and its groups of stores. Derive `grimoire.Data`
on your own component types. They can hold numbers, text, entities, options, lists, maps,
short arrays and other types with `Data`. Wrap anything you rebuild each step in `Unsaved`.

```blood
@derive(grimoire.Data, Default) pub struct House { pub rooms: u32 = 1, pub owner: grimoire.Entity = grimoire.NOBODY }

@derive(grimoire.Store, grimoire.Save, Default)
pub struct Town {
    pub ents: grimoire.Entities
    pub houses: grimoire.Paged<House>
    pub day: grimoire.Res<u64>
    /// Rebuild the noise queue each step. Leave it out of saves.
    pub noise: grimoire.Unsaved<grimoire.Queue<u32>>
}
pub const VERSION: u64 = 2

pub fn save(w: Town) -> Vec<u8> fails { grimoire.SaveError } { grimoire.snapshot(w, VERSION)?.bytes() }

pub fn load(bytes: [u8]) -> Town fails { grimoire.SaveError } {
    let old = grimoire.Snapshot.open(bytes)?
    if old.version < 2 {
        let _ = old.rename("homes", "houses")
        let _ = old.forget("weather")
    }
    old.load<Town>()?
}

pub fn same(a: Town, b: Town) -> bool { grimoire.digest(a) == grimoire.digest(b) }
```

Snapshots match stores and fields by name, also deep inside a list, an option or an enum. New
ones start with their defaults. You can switch between `Paged`, `Packed` and `Tracked` without
converting old saves.

If a name disappears or a type changes, `load` reports which one, with its path. Before loading,
use `rename` for a new name or `forget` to discard old data. Both take a path into a value too,
such as `old.rename("bags.items.worth", "bags.items.price")`. To change a type, use
`fill` to read the old store, load the rest of the world, then convert the values.

`snapshot` fails when the world couldn't be loaded again, such as when a system wrote to
the row of an entity that was already gone, or a value is nested more than 200 deep.
The error names the store.

`Snapshot.open` checks the file format and checksum. Loading also checks that
component rows belong to live entities. Use `digest` to compare saved state, as
the [turn-based battle](games/tactics/) does after each order. When two digests differ,
`grimoire.differs(a, b)` says where: `houses.rooms of 3v1: 2, not 4`.

To save one value without a world, use `snapshot_value` and `load_value`. A world or group can
hold a `Vec` of groups that derive `Save`. A type that writes its own `grimoire.Bytes` also needs
a `shape`, a short text that you change whenever its bytes change:

```blood
impl grimoire.Fields for Color { fn shape(mut s: grimoire.Shape) -> () { s.say("color 1") } }
```

After you load a world or undo a step, start over with anything you kept outside it.
Let go of an `Entity` or `Reader` from later than the snapshot, set `seen` to 0, and call
`look_again` on each `Watcher`.

## Threads

Only `Paged` stores can be split across threads. Here each worker reads `heat`,
updates its own pages of `health` and records rows with no health left in `out`.
`share` returns one result for each page that has rows, in page order, whichever worker
finishes first.

```blood
/// Apply heat damage and collect rows with no health left, one list per page.
pub fn burn(mut health: grimoire.Paged<u32>, heat: grimoire.Paged<u32>) -> Vec<Vec<grimoire.Row>> needs { std.tasks.Tasks } {
    grimoire.share<u32, Vec<grimoire.Row>>(mut health) { mut parts =>
        std.tasks.par_for_chunks_mut(mut parts, grimoire.CHUNK) { _i, mut mine =>
            grimoire.each2_in(mut mine, heat) { r, mut h, much, mut out =>
                h = h.saturating_sub(much)
                if h == 0 { out.push(r) }
            }
        }
    }
}
```

Use `share2` to update two stores together, or `survey` to read without changing
any stores. Inside the worker, use the `_in` forms of the usual functions.
For example, `each` becomes `each_in` and `scan2_where` becomes `scan2_where_in`.

You can also run whole systems together with `together2` through `together4`.
Give each its own store or group to change. Here one system moves the pack
while another heals it.

```blood
pub fn heal(mut health: grimoire.Paged<u32>) { grimoire.each(mut health) { _r, mut h => h += 1 } }

pub fn move_and_heal(mut pos: grimoire.Paged<Vec2>, mut health: grimoire.Paged<u32>, vel: grimoire.Paged<Vec2>, stunned: grimoire.Tag) needs { std.tasks.Tasks } {
    grimoire.together2(mut pos, mut health) { mut jobs =>
        std.tasks.par_for_chunks_mut(mut jobs, 1) { _i, mut mine =>
            grimoire.job2(mut mine, { mut p => drift(mut p, vel, stunned) }, { mut h => heal(mut h) })
        }
    }
}
```

Run the game inside `provide { std.tasks.PoolTasks } { .. }` and set `BLOOD_THREADS`
to try different thread counts. Splitting up work takes time. In our tests, systems
that took less than about 30 microseconds saw no gain. Measure yours before splitting it.

We got identical results with 1, 2, 3, 4, 8 and 12 threads. The Wasm build also
matched the native build. The tests pass on arm64 and x86-64, but we haven't compared a
whole game between the two.

## Speed

In this benchmark, Grimoire was about four times faster at adding or removing a
component. Looking up single entities took about as long in both with 100,000 entities.
With a million, tables were faster. Tables were also faster at moving a whole group,
especially when only a few entities had both position and velocity. That mostly turned
around once entities had many different combinations of components.

Times are in nanoseconds per matching entity. The column headings give the
total number of entities in the world.

| Operation | Tables, 100,000 | Grimoire, 100,000 | Tables, 1,000,000 | Grimoire, 1,000,000 |
| --- | --- | --- | --- | --- |
| Add or remove a component | 7.1 | **1.8** | 8.3 | **1.8** |
| Look up a random entity by handle and move it, all match | 2.5 | 2.5 | **10** | 11 |
| Look up a random entity by handle and move it, about 1 in 4 match | 2.5 | 2.5 | **7.6** | 12 |
| Add velocity to position, all match | **0.25** | 0.29 | **0.26** | 0.55 |
| Add velocity to position, about 1 in 4 match | **0.26** | 1.4 | **0.27** | 2.3 |
| Add velocity to position, 1 in 10 match | **0.25** | 1.8 | **0.25** | 3.3 |

The more ways entities differ, the more tables they need. So we also added velocity to
position in worlds with 20 yes-or-no tags, such as `stunned` or `poisoned`, each on a
random 1 in 10 entities. Instead of one or two tables, that took between 1,000 and
11,400. The tables slowed down and Grimoire didn't.

| Add velocity to position | Tables, no tags | Grimoire, no tags | Tables, 20 tags | Grimoire, 20 tags |
| --- | --- | --- | --- | --- |
| 3,000 entities, all match | **0.13** | 0.17 | 0.88 | **0.17** |
| 3,000 entities, 1 in 10 match | **0.13** | 1.2 | 2.4 | **1.2** |
| 100,000 entities, all match | **0.24** | 0.29 | 0.46 | **0.28** |
| 100,000 entities, 1 in 10 match | **0.24** | 1.8 | **1.3** | 1.8 |

Some table engines can keep chosen components outside their tables to avoid this.
Ours can't.

We measured on one thread of an M4 Pro against a [small table store](bench/tables.blood)
built for this comparison. It is simpler than a full engine, and doesn't check whether
a handle is stale as Grimoire does. Each time is the best of several rounds. The rest
of a program affects how Blood inlines a loop, and can make the same pass up to three
times slower. Adding velocity when all match has taken up to 1.1 ns in our programs. [Run the benchmark](#example-games) and measure your own game.

In the [bullet storm](games/storm/), about 92,000 entities are alive at once.
Each step, 1,000 bullets spawn and about as many disappear. The median step took
0.52 ms on one thread and 0.28 ms on four. A save was 2 MB. The best times were
1.3 ms to save and 3.1 ms to load.

## Is it for your game?

Grimoire suits games where entities often gain and lose components, or come and go, and
where you want to write rules as plain functions. It keeps its speed when entities differ
in many ways, such as each having its own mix of effects. If most of your systems visit
a small, scattered fraction of several hundred thousand entities, tables may suit your
game better.

You define component types at compile time. Mods can't add new types while the
game runs. Grimoire has no editor or networking. Both library packages declare
no capabilities and use no unsafe code. Blood changes often, so each release of
Grimoire specifies the version it needs.

## Example games

- In the [bullet storm](games/storm/), ships fire rings of bullets. Workers check
  for hits in parallel. The game applies them in row order.
- In the [turn-based battle](games/tactics/), units take blows for their allies.
  The game runs two copies of each battle. It undoes and replays
  orders in one copy and checks that the worlds still match.

Run the games, tests and benchmarks from the root of this checkout.

```sh
blood test                               # test both packages and both games
blood run --release bench.main           # compare stores with tables
blood run --release bench.threads.main   # compare one thread with the worker pool
blood run --release storm.main           # time the storm and print its digest
blood run --release tactics.main         # check each order against a replay with undo
```

## Licence

MIT. See [LICENSE](LICENSE).
