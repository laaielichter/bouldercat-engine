# Night Watch: the rules

You guard a camp against slimes.

**Nights.** A night lasts 20 seconds. In that time a slime comes from the edge every 2 seconds, the first one at once, and
every fourth is a big one. When the time is over and no slime is left, the shop opens. When you close the shop, the next night
begins. The first night is number 1.

**Slimes.** They walk straight to you. In the first night a small one goes 40 pixels per second and a big one 25, and every
night after that all of them go 5 faster than the night before. A small slime takes 1 damage, a big one 3. A hit pushes a slime
24 pixels away in half a second. It does not walk meanwhile, and goes on when that is over.

**You.** You have 3 hearts. A slime that comes within 14 pixels takes one, and then nothing hurts you for 1 second. Without
hearts the game is over, and Enter begins a new game: night 1, 3 hearts, no coins and nothing from the shop.

**The sword.** It hits every slime in front of you, up to 40 pixels away, in the direction you walked last. Slimes beside and
behind you are not hit. You can strike every 0.4 seconds.

**Coins.** A small slime leaves 1 coin's worth and a big one 3. A coin jumps up first, and you can take it 0.4 seconds later by
touching it.

**The shop.** Boots cost 5 and make you 15 pixels per second faster. A sharper sword costs 8 and does 1 more damage. Both can be
bought three times. A heart costs 3, and you can't have more than 3.

**Pause.** Escape stops the game, and Escape again lets it go on where it was.
