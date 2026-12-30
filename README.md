# Grimoire

An entity component system for games written in [Blood](https://github.com/anomalyco/blood).

It is early. It needs Blood 0.0.28.

## A world

A world is a struct of your own. Each component gets a store, and a feature can bring its stores as a group.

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

| Store | Use it for |
|---|---|
| `Paged<T>` | Most components |
| `Packed<T>` | Values that few entities have, or that are large |
| `Tag` | A yes or no |
| `Res<T>` | One value for the whole world |
| `Tracked<T>` | Values whose changes somebody wants to know about |
| `Links<T, R>` | Who has to do with whom |
| `Timer` | Something that happens later |
| `Queue<T>` | Events |
| `Index<K>` | Finding an entity by a name or number of your own |
| `Grid` | Who is near. In its own package, `grimoire_grid` |

## Systems

A system is a function that takes the stores it uses. The compiler refuses a write to any store that isn't marked `mut`.

```blood
/// Moves everybody who isn't stunned.
pub fn drift(mut pos: grimoire.Paged<Vec2>, vel: grimoire.Paged<Vec2>, stunned: grimoire.Tag) {
    grimoire.each2_where(mut pos, vel, { i => ~stunned.bits(i) }) { _r, mut p, v => p.x += v.x; p.y += v.y }
}
```

The filter answers for 64 entities at a time, one bit each. `&`, `|` and `& ~` mean and, or and without.

The body can also use the system's other stores, but not the ones it is going over. When a rule spawns, despawns or changes who has what, use a cursor. Its body may do anything to the world. It still visits whoever joins ahead of it, and skips whoever left.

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

## Entities and rows

An `Entity` is a handle to keep. A `Row` is where that entity is right now, and it is what stores take. `find` turns one into the other, and finds nobody once the entity is gone, even if its slot is in use again.

```blood
pub fn hurt(mut w: World, target: grimoire.Entity, by: u32) {
    if w.ents.find(target) is .Some(r) {
        let _ = w.combat.health.edit(r) { mut h => h = h.saturating_sub(by) }
    }
}
```

Don't keep a `Row` past the step you got it in. Only the `Entity` knows when somebody else has moved in.

## Links

A link goes from one entity to another and carries a value. When either end is despawned, the link is gone too, so a link never leads to whoever gets the slot next. With `Bound`, the source also ends when its target does. With `Loose`, it lives on.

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

/// The one a monster is angriest at.
pub fn foe(anger: grimoire.Links<u32, grimoire.Loose>, monster: grimoire.Row) -> Option<grimoire.Row> {
    let worst: u32 = 0
    let who: Option<grimoire.Row> = .None
    anger.each_from(monster) { r, much => if much > worst { worst = much; who = .Some(r) } }
    who
}
```

`each_to` goes the other way: everybody who is angry at somebody.

## Time, events and chance

A timer counts whatever your game counts, as long as it only goes up. Setting it again replaces it. Events wait in a queue until you clear it, and each reader gets every event once. `chance` rolls for one entity, step and purpose, so a new roll in one rule never changes the outcome of another.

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

## Changes

`Tracked` numbers every write. Keep the number you were at, and ask later what changed since. Every player can have a number of their own.

```blood
/// Whose health changed since `seen`, and the number to ask with next time.
pub fn news(w: Arena, seen: u64, mut out: Vec<(grimoire.Entity, u32)>) -> u64 {
    let at = grimoire.Cursor.new()
    while (at.step(w.health.words()) { i => w.health.changed(i, seen) }) is .Some(r) { out.push((w.ents.id(r), w.health.get(r))) }
    w.health.now()
}
```

`lost` finds the rows whose value is gone. A slot may have a new owner by then, so whoever keeps track of others should remember their `Entity`.

## Who is near

`Grid` puts entities on whole-numbered places in layers. A search names the layers it looks in, so a floor, another map or a private copy of a room stays out of sight until you ask for it.

```blood
pub fn shout(w: Arena, from: grimoire.Row, mut heard: Vec<grimoire.Row>) {
    heard.clear()
    if w.places.get(from) is .Some(here) { w.places.around([here.layer], here, 12, mut heard) }
}
```

## Saving, undo and comparing

A snapshot is a whole world in one value. Derive `grimoire.Save` on the world and its groups, and `grimoire.Data` on the types in them. Then you can write it to a file, go back to it as often as you like, or compare two worlds by one number.

```blood
@derive(grimoire.Data, Default) pub struct House { pub rooms: u32 = 1, pub owner: grimoire.Entity = grimoire.NOBODY }

@derive(grimoire.Store, grimoire.Save, Default)
pub struct Town {
    pub ents: grimoire.Entities
    pub houses: grimoire.Paged<House>
    pub day: grimoire.Res<u64>
    /// Worked out again every step, so it isn't saved.
    pub noise: grimoire.Unsaved<grimoire.Queue<u32>>
}
pub const VERSION: u64 = 2

pub fn save(w: Town) -> Vec<u8> { grimoire.snapshot(w, VERSION).bytes() }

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

Snapshots go by the names of stores and fields. A new store or field starts with its default, and changing `Paged` to `Packed` needs nothing. When a store or field is gone, or its type has changed, `load` fails and names it, so nothing is lost in silence. `rename`, `forget` and `fill` deal with those.

A loaded world goes on exactly as the original would have, and a snapshot has the same bytes on every machine. Damaged and forged files are refused.

## Threads

`share` splits a store's pages over the threads, and each thread changes its own. They can read any other store. Whatever a thread wants to tell goes in `out`, and `share` returns those in row order. So the outcome is the same with one thread, with twelve, and in Wasm, which has one.

```blood
/// Everybody burns, and those who are out of health come back in row order.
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

`share2` shares two stores, for the passes that change both. `survey` changes nothing and only looks. Every pass has a form for it: `each` becomes `each_in`, `scan2_where` becomes `scan2_where_in`.

`together2` to `together4` run whole systems at once, each with a store or group of its own to change:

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

Handing out the work takes time too. A system that needs less than about 30 microseconds gains nothing, so measure before you share it. Start the game inside `provide { std.tasks.PoolTasks } { .. }`, and set `BLOOD_THREADS` to try another number of threads.

## Working on it

```sh
blood test                            # tests, for both packages and both games
blood run --release bench.main        # against tables, and the cost of everything else
blood run --release bench.threads.main  # one thread against all of them
blood run --release storm.main        # the bullet storm, which must come out the same with any BLOOD_THREADS
blood run --release tactics.main      # battles with undo, in two worlds that must stay the same
```

## Licence

[MIT](LICENSE)
