// 裝備知識庫:給 AI 判斷「哪些屬性值錢」用。
// 來源:2026-12-29 對 1.0.1(Conquerors of Wraeclast)的調研——poe.ninja 轉述的升華佔比、
// RankedBoost / KamiLabs / poebuilds.cc 的配置攻略、metabot 的詞綴表。
// 標 (guide) 的是攻略作者的說法,標 (inferred) 的是從配置需求推出來的,都不是成交數據。
// 賽季或版本更新後要重查,改這個檔就行。
const knowledgeDate = '2026-12-29';
const knowledgePatch = '1.0.1';

const _general = '''
MARKET KNOWLEDGE (PoE2 $knowledgePatch, researched $knowledgeDate; guide-based, not sales data)

Who buys (softcore trade, share of characters): Master at Arms 23% (two-hand sword Eviscerate/Engage/Cyclone,
physical, no crit, life + armour), Acolyte of Chayula 11% (daggers or bow, chaos/poison, life + ES),
Knight 7.5% rising (two-hand sword, armour, block), Infiltrator 7% (traps / daggers, evasion + ES),
Infernalist 6% (minions, sceptre, ES), Assassin 5.5% (daggers poison, crossbow), Ritualist 5.4% rising
(magic-find, 3 rings), Deadeye 5% (bow, Ice Shot / Lightning Arrow), Gemling 4% (crossbow fire/ignite),
Titan 4% (maces, armour stacking, cannot crit). Physical is ~53% of damage types; only ~15% of characters crit.
Casters (Lich, Sorceress) and spear users are a small part of the market.

Demand for a modifier across those builds:
HIGH: maximum Life; elemental resistances; physical damage on martial weapons; "+# to Level of all Melee
Skills" (amulet, gloves, weapon); "+# to Level of all Attack Skills" (weapon); "+# to Level of all Projectile
Skills" (bow, crossbow, quiver, amulet); "Adds # to # Physical Damage to Attacks" (rings, gloves); "% of Armour
also applies to Elemental Damage" with high armour; Spirit (amulet, body); Movement Speed 30-35% on boots;
mana leech / mana on kill for attackers; Dexterity and Intelligence (many builds are short of them).
MEDIUM: chaos resistance; energy shield and evasion/ES bases; "increased Rarity of Items found" (rings above
all — Ritualist wears three); attack speed; added fire / cold / lightning damage to attacks (each wanted by a
minority); accuracy; block; "reduced Attribute Requirements"; Deflection on evasion bases.
NICHE: minion levels / allies damage / Spirit on sceptres (minion builds ~9%); trap skill levels; spell
levels, spell damage, cast speed (few casters); critical hit chance and critical damage bonus (few crit
builds); cooldown recovery; maximum mana; maximum Rage; ailment magnitude; quarterstaff elemental mods.
ALMOST NOBODY: element-specific spell staves; spear mods; thorns; life regeneration; stun threshold; light
radius; flat evasion on jewellery; crit on two-hand melee weapons and maces.
''';

const _principles = '''
Pricing principles:
- Synergy beats count: two or three top-tier modifiers one build uses are worth more than six mediocre ones.
  Three or more tier 1-2 modifiers for the same build is a strong item. Do not price by number of affixes.
- Tiers: in PoE2 1.0 TIER 1 IS THE BEST; larger tier numbers are weaker. Tier 1 usually needs item level 82.
- Item level matters only through which tiers it allows; a low item level with low tiers is a levelling item.
- Level requirement ("req_level"): an item usable at a low level is a LEVELLING item. Its buyers are players
  levelling a new character, who pay for strong stats they can equip early (high DPS weapon, movement speed
  boots, +skill levels, resistances). The program compares such items only with others of a similar level
  requirement. For endgame items (requirement 65+) the requirement no longer matters.
- Armour pieces are judged by BASE and DEFENCE first: the base type fixes which defences the piece has (armour,
  evasion, energy shield or a hybrid) and how high they start, and buyers of each archetype only look at their
  own defence type. A piece whose defence is far below what top bases reach is a levelling piece however good
  its other modifiers are; a piece with top defence for its type is a real endgame item. Rough endgame levels
  at 20% quality (guide / listings): body armour ~1000+ armour or evasion, ~400+ energy shield; helmet ~400+
  armour or evasion, ~150+ energy shield; hybrids about half of each.
- A rune / augment socket adds almost nothing (about 1 Exalted). Open affixes add some crafting value.
- Resistances are supporting value: use the total. Chaos resistance is a valued extra, not a price driver.
- Attributes adjust the price slightly; they are not a driver (exception: +all attributes on amulets).
- Many much better items listed cheaply means this item is nearly worthless.
- Exalted Orbs are inflating: about 370 Exalted per Divine and about 20 Exalted per Chaos on $knowledgeDate.
  Quote anything above trivial value in Divine or Chaos.
''';

const _martial = '''
MARTIAL WEAPON (this slot): value = physical DPS (or elemental DPS for the few elemental builds) plus skill
levels. Buyers scale ONE damage type, so do not add physical and elemental together when judging.
Anchors (guide, Dec 27-28): two-hand sword 700+ pDPS with +3 attack skills > 100 div; 550-560 pDPS sold ~7
div and ~600 is "enough"; crossbow ~800 DPS with attack levels ~20-25 div; a 650 DPS crossbow is worth "a few
Chaos". So endgame weapons start around 550-600 pDPS; below ~400 pDPS a weapon is a levelling item worth an
Exalted or less whatever else it has.
Level caps: two-hand weapons and crossbows +5, one-hand / bow / spear +4. "+3 to Level of all Attack Skills"
is an essence craft. Good extras: attack speed, critical hit chance / damage (crit builds only), maximum Rage,
additional projectile / bolts, mana leech. Filler: light radius, accuracy, life or mana on kill, life per hit,
single attributes, stun buildup. Top tier-1 values: % physical 170-179, attack speed 17-19% (bow, crossbow) or
26-28% (melee), "% increased Elemental Damage with Attacks" 120-139 (two-hand, crossbow) / 87-100 (one-hand).
Demand by type: two-hand swords are the biggest market (Master at Arms, Knight); daggers (Acolyte, Infiltrator,
Assassin) want physical + attack levels + attack speed; bows want physical or cold + projectile levels;
crossbows: Gemling wants physical + fire, Tactician wants elemental + "% Elemental Damage with Attacks";
maces (Titan, Warbringer) want physical + melee levels and never crit; spears and quarterstaves are thin
markets.
''';

const _caster = '''
CASTER WEAPON / FOCUS (this slot): 1.0 reworked these — skill levels are prefixes with lower caps (wand +3 all
spells / +4 one element, staff +4 / +5, sceptre +4 minion, focus +1). Ignore any early-access "+7 staff" logic.
Premium (inferred): spell or element levels, "more Spell Damage" (wand 52-57%, staff 88-99%), damage gained as
extra element; sceptre: minion levels, increased Spirit 61-65%, "Allies in your Presence deal increased
Damage". A sceptre without minion levels is weak. Good: cast speed, spell critical chance, focus energy
shield. Filler: mana on kill, light radius, Intelligence. The caster market is small this league and generic
caster rares are cheap; minion sceptres sell for a few Divine (guide).
''';

const _offhand = '''
QUIVER / SHIELD / BUCKLER (this slot): quiver value (inferred) = "% increased Damage with Bow Skills", added
physical or cold damage, attack speed, critical hit chance, additional projectile chance; "+1 projectile
skills" is common. Shield / buckler: life 180-199, block, high defence, "% of Armour also applies to Elemental
Damage" 44-50% (tower shield) or Deflection (buckler); "+% to maximum resistances" is the shield-only premium
(inferred). Many top builds use unique shields, which limits rare shield prices.
''';

const _body = '''
BODY ARMOUR (this slot): premium = Spirit (tier 1 is 57-61; ~30+ already matters) together with high defences
or life (life tier 1 is 225-250). Armour bases: life + armour + "% of Armour also applies to Elemental Damage"
(44-50%) for Master at Arms / Knight / Titan. Evasion bases: evasion + Deflection (24-26%) + Spirit for
Deadeye / Pathfinder. Energy shield and evasion/ES bases: high ES + Spirit for Acolyte, Infiltrator, Lich.
Good: two or three resistances, chaos resistance. Filler: thorns, stun threshold, life regeneration, reduced
ailment duration, attribute requirements. Many top builds wear a unique chest, so only clearly strong rare
chests sell well.
''';

const _helmet = '''
HELMET (this slot): premium = "+2 to Level of all Minion Skills" (minion builds) or very high energy shield.
Good: life 160-179, resistances, critical hit chance (crit builds), Rarity of Items found, Deflection or "% of
Armour also applies to Elemental Damage" (38-43%). Filler: accuracy, light radius, life regeneration.
''';

const _gloves = '''
GLOVES (this slot): premium = "+2 to Level of all Melee Skills", attack speed 14-16%, added physical damage to
attacks (other elements for the builds that use them). Good: life 140-159, mana leech, resistances, chaos
resistance, Rarity, critical hit chance. Filler: life or mana on kill, life per hit.
''';

const _boots = '''
BOOTS (this slot): Movement Speed decides everything — 35% is tier 1, 30% is the minimum buyers accept, and
below 30% the boots are a levelling item. Then life or energy shield plus resistances. Good extras: Rarity,
attributes, Deflection or "% of Armour also applies to Elemental Damage". Filler: stun threshold, ailment
duration, life regeneration.
''';

const _amulet = '''
AMULET (this slot): "+# to Level of all Melee / Projectile / Spell / Minion Skills" is the slot-defining
modifier (cap +3); an amulet without it has little value. Melee and Projectile levels have the biggest markets.
Spirit (tier 1 is 47-50) is the second driver. Anchors (guide): +4 melee with Spirit and life 85-90 div; a +2
version "does the job"; +2 minion with 30+ Spirit about 2 div, +1 about 58 Exalted. Good: life 140-159,
critical damage bonus / critical hit chance (crit builds), all resistances 17-18%, all attributes 23-24,
Rarity, energy shield %. Filler: accuracy, mana regeneration, single attributes, life regeneration.
''';

const _ring = '''
RING (this slot): premium for attack builds = "Adds # to # Physical Damage to Attacks" (largest market), then
added cold / fire / lightning to attacks for the builds using that element; several flat-damage lines together
are strong. "increased Rarity of Items found" is valuable here because the magic-find Ritualist wears three
rings. Casters want % elemental or chaos damage 35-40% and cast speed (small market). Good: resistances, all
resistances 15-16%, chaos resistance, life 120-139, mana leech / mana on kill, Dexterity or Intelligence.
Filler: light radius, life or mana on kill, life regeneration, evasion, accuracy.
''';

const _belt = '''
BELT (this slot): rare belts are plain support items — life 160-179, resistances, chaos resistance, armour,
Strength; flask and charm charge modifiers are a small bonus. Charm slots are an implicit of the base, not a
rolled modifier. The best belts are uniques (Headhunter, Mageblood), so rare belts rarely sell for much.
''';

const _jewel = '''
JEWEL (this slot): two prefixes and two suffixes, no item level gate. Value comes from several modifiers that
all serve one skill or archetype (for example attack damage + physical damage for melee). 1.0 lowered jewel
values and removed critical hit chance from jewels. Most builds use unique jewels; rare jewels are cheap unless
three or four lines fit one popular build.
''';

/// 給 AI 的知識:通用原則 + 這件裝備所屬部位的那一段。
String knowledgeFor(String? category) {
  final c = category ?? '';
  var slot = '';
  if (const ['weapon.wand', 'weapon.staff', 'weapon.sceptre', 'armour.focus'].contains(c)) {
    slot = _caster;
  } else if (c.startsWith('weapon.')) {
    slot = _martial;
  } else if (const ['armour.quiver', 'armour.shield', 'armour.buckler'].contains(c)) {
    slot = _offhand;
  } else {
    slot = const {
          'armour.chest': _body,
          'armour.helmet': _helmet,
          'armour.gloves': _gloves,
          'armour.boots': _boots,
          'accessory.amulet': _amulet,
          'accessory.ring': _ring,
          'accessory.belt': _belt,
          'jewel': _jewel,
        }[c] ??
        '';
  }
  return '$_general\n$_principles\n$slot';
}

/// 下結論那一步只需要定價原則和這個部位的行情,不用再帶「誰在買」那一大段。
String knowledgeForVerdict(String? category) {
  final full = knowledgeFor(category);
  return full.substring(full.indexOf('Pricing principles:'));
}
