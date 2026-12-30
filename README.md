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

## Working on it

```sh
blood test                            # tests, for the library and the storm
blood run --release bench.main        # against tables, at three sizes
blood run --release storm.main        # the bullet storm
```

## Licence

[MIT](LICENSE)
