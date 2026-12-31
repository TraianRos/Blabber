-- Blabber: phrase lists and node names used by the original click triggers.
local _, ns = ...

ns.CORPSE_PHRASES = {
    "Let's see what we have here...",
    "Let's see what you've got.",
    "You won't be needing this.",
    "Let's check the pockets.",
    "What's in the bag?",
    "I'll take that.",
    "You dropped something!",
    "Thanks for the goodies!",
    "I'll be taking that.",
    "Well, hello there, treasure!",
    "Your pockets are mine now!",
    "Dead but generous!",
    "Time for a little looting!",
    "I'll put this to good use.",
}

ns.SKINNING_PHRASES = {
    "Let's cut!",
    "Time to get under their skin!",
    "This hide looks valuable!",
    "Just a little skin-deep work!",
    "I'm sure they won't mind...",
    "Leather doesn't collect itself!",
    "Let's get this hide off!",
    "A clean cut makes all the difference!",
    "Don't worry, I know what I'm doing!",
    "That's some quality leather!",
    "I'll have that skin, thank you!",
    "A bit of hide and seek!",
    "Just trimming the excess!",
    "Cut, cut, cut!",
}

ns.CONTAINER_PHRASES = {
    "Let's see what we have here...",
    "What's inside? Only one way to find out!",
    "Come on, be full of treasure!",
    "I wonder what someone left behind.",
    "Finders keepers!",
    "Please contain something valuable...",
    "Treasure hunting never gets old!",
    "I do love a good surprise!",
    "Let's crack this open!",
    "One person's junk is my treasure!",
    "Could be gold, could be garbage!",
    "I have a good feeling about this one.",
    "Hopefully nobody's watching...",
    "Let's see if fortune favours me!",
    "Let's see what secrets you're hiding!",
    "I didn't come all this way for an empty box!",
    "Surely there's something good in here!",
    "Time to do some quality rummaging!",
    "I hope whoever left this won't mind!",
    "Let's turn curiosity into profit!",
    "Jackpot... hopefully!",
}

ns.MINING_PHRASES = {
    "Diggy diggy hole!",
    "Rock and stone!",
    "There's gold in them rocks!",
    "Time to make some dents!",
    "This rock isn't going to mine itself.",
    "A little treasure never hurt anyone.",
    "Let's crack this beauty open!",
    "I can smell the riches!",
    "One man's rock is another man's fortune.",
    "Smash first, ask questions later!",
    "Don't mind if I mine!",
    "That's a shiny-looking rock!",
    "Pickaxe therapy. Very relaxing.",
    "Let's see what this lump is hiding.",
    "Another day, another pile of rocks.",
    "I dig this!",
    "Time to turn stone into gold!",
    "If it's shiny, it's mine!",
    "Well, look what the Earth coughed up!",
    "Rock!",
}

ns.HERB_PHRASES = {
    "Let's pull this thing out...",
    "Nature's finest, coming right up!",
    "Just picking up some leafy loot.",
    "Free herbs? Don't mind if I do!",
    "Time to get down to earth.",
    "This should spice things up!",
    "One weed at a time!",
    "Who needs a garden when you've got the wild?",
    "I'm rooting for this one!",
    "Freshly picked and ready to sell!",
    "A good herb is hard to find!",
    "Just another day in the bushes.",
    "The things I do for a few herbs...",
    "Nature is surprisingly profitable.",
    "This leaf looks expensive!",
    "Gather round, it's herb time!",
}

ns.LICK_PHRASES = {
    "Yumm... Tasty!",
    "Mmm... Delicious!",
    "Now that's a flavour!",
    "A little taste won't hurt!",
    "Nom nom nom!",
    "Could use a little seasoning!",
    "Just a little snack!",
    "Mmm... I like that!",
    "A taste of perfection!",
    "Oh, that's rather nice!",
    "Delightful!",
    "Tastes better than it looks!",
    "Just checking the flavour!",
    "Well, that's interesting...",
    "Not bad at all!",
    "A little lick of luxury!",
    "That's some good stuff!",
    "Mmm... More please!",
    "Sweet as honey!",
    "I approve of this flavour!",
    "Worth every lick!",
}

ns.HERB_NAMES = {
    -- Classic
    "Peacebloom", "Silverleaf", "Earthroot", "Mageroyal",
    "Briarthorn", "Stranglekelp", "Bruiseweed", "Wild Steelbloom",
    "Grave Moss", "Kingsblood", "Liferoot", "Fadeleaf", "Goldthorn",
    "Khadgar's Whisker", "Wintersbite", "Firebloom", "Purple Lotus",
    "Arthas' Tears", "Sungrass", "Blindweed", "Ghost Mushroom",
    "Gromsblood", "Golden Sansam", "Dreamfoil", "Mountain Silversage",
    "Plaguebloom", "Sorrowmoss", "Icecap",

    -- The Burning Crusade
    "Felweed", "Dreaming Glory", "Ragveil", "Flame Cap", "Terocone",
    "Ancient Lichen", "Netherbloom", "Nightmare Vine", "Mana Thistle",

    -- Wrath of the Lich King
    "Goldclover", "Tiger Lily", "Talandra's Rose", "Adder's Tongue",
    "Icethorn", "Lichbloom", "Frost Lotus",

    -- Cataclysm
    "Cinderbloom", "Stormvine", "Azshara's Veil", "Heartblossom",
    "Whiptail", "Twilight Jasmine",

    -- Mists of Pandaria
    "Green Tea Leaf", "Rain Poppy", "Silkweed", "Snow Lily",
    "Fool's Cap",

    -- Warlords of Draenor
    "Frostweed", "Fireweed", "Gorgrond Flytrap", "Starflower",
    "Nagrand Arrowbloom", "Talador Orchid",

    -- Legion
    "Aethril", "Dreamleaf", "Foxflower", "Fjarnskaggl", "Starlight Rose",

    -- Battle for Azeroth
    "Akunda's Bite", "Anchor Weed", "Riverbud", "Sea Stalk",
    "Siren's Pollen", "Star Moss", "Winter's Kiss",

    -- Shadowlands
    "Marrowroot", "Rising Glory", "Vigil's Torch", "Widowbloom",
    "Death Blossom",

    -- Dragonflight
    "Hochenblume", "Saxifrage", "Bubble Poppy", "Writhebark",
    "Arathor's Spear", "Mycobloom", "Blessing Blossom",
}

-- Phrases added to the defaults later, oldest update first. Existing events get each
-- update once, so phrases the player deletes stay deleted. Only add at the end.
ns.PHRASE_UPDATES = {
    { event = "corpse", list = ns.CORPSE_PHRASES, phrases = {
        "Please remain dead while under strict looting laws.",
        "Your corpse is under new jurisdiction.",
        "I'm not stealing, I'm inheriting.",
        "This corpse is under new management.",
        "Your belongings are important to us.",
        "We thank you for this contribution towards our retirement fund.",
        "I will treasure this more than you ever did.",
        "A tragic end....and a marvelous opportunity.",
        "Rest in peace.",
        "I unsubscribed you from your possessions. You're welcome.",
        "I came. I saw. I appropriated.",
        "I don't remember asking for permission.",
        "I've developed an emotional attachment to your wares.",
        "Awwwwe, you thought I was done? How cute...",
        "Think of this as a...long term investment.",
        "That's all you had?? Embarrassing...",
    } },
    { event = "skinning", list = ns.SKINNING_PHRASES, phrases = {
        "Your death has been monetized.",
        "A little exfoliation never hurt anybody.",
        "It's OK. I can revive you... as a belt.",
        "You have a lovely hide. Shame about the rest.",
        "Uuuh... such a skinny legend.",
        "It puts the lotion on the skin.",
    } },
}
for _, update in ipairs(ns.PHRASE_UPDATES) do
    for _, text in ipairs(update.phrases) do update.list[#update.list + 1] = text end
end

-- Used instead of every event's own phrases in Moo mode.
ns.MOO_PHRASES = {
    { text = "Moo!", weight = 2 },
    { text = "Moooo...", weight = 1 },
    { text = "Moooooo!", weight = 1 },
    { text = "Moo?!", weight = 1 },
    { text = "MOO!", weight = 1 },
    { text = "Moo.", weight = 2 },
    { text = "Moo...", weight = 2 },
    { text = "Mooooo...", weight = 1 },
    { text = "Mooo...", weight = 2 },
    { text = "Mooo.", weight = 2 },
    { text = "Mmmmoo.", weight = 1 },
    { text = "Mooooooh.", weight = 1 },
    { text = "Mwooo.", weight = 1 },
    { text = "Muuuuh.", weight = 1 },
    { text = "Moooh?!", weight = 1 },
    { text = "MmmMOO.", weight = 1 },
    { text = "MOOooOOoo.", weight = 1 },
    { text = "Moo Moo.", weight = 1 },
}
