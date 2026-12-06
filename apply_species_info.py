"""Fill in species information (habitat, distribution, diet, behaviour, ecology, conservation, facts).

Run from your project folder:   python apply_species_info.py
 - fills only EMPTY fields (or fields that still contain "STARTER TEXT"): text you wrote yourself is kept
 - makes the backend pass distribution / diet / behaviour / facts through to the app
 - backups go to backup_species_info\\
Then restart the backend and hard-refresh the app.
The text is a general-knowledge summary, not copied from the linked sources: check it (especially IUCN categories,
which change) before publishing anywhere.
"""
import json
import shutil
from pathlib import Path

IUCN = "https://www.iucnredlist.org/search?query={}&searchType=species"
FB = "https://www.fishbase.se/summary/{}"
SLB = "https://www.sealifebase.se/summary/{}"


def src(name, base):
    return [base.format(name.replace(" ", "-")), IUCN.format(name.replace(" ", "%20"))]


D = {
 "Amphiprion ocellaris": dict(common_name="Ocellaris clownfish", sources=src("Amphiprion ocellaris", FB),
  biology="Small orange clownfish with three white bands edged in thin black lines; grows to roughly 11 cm.",
  habitat="Sheltered coral reefs and lagoons in shallow water, living among the tentacles of host sea anemones.",
  distribution="Eastern Indian Ocean and western Pacific: Andaman Sea, Southeast Asia and northern Australia north to the Ryukyu Islands.",
  diet="Omnivore: algae, zooplankton and small crustaceans, plus scraps from its host anemone.",
  behaviour="Lives in a small group in one anemone: a breeding pair and smaller non-breeders. All start as males and the dominant one can become female.",
  ecological_importance="Takes part in a mutualism with its host anemone, which gives it shelter; the fish can defend the anemone and supply nutrients.",
  conservation_status="Least Concern (IUCN). Collected for the aquarium trade.",
  facts="Clownfish are born male and the dominant fish of a group can change sex to female. The film Finding Nemo made this fish famous."),
 "Amphiprion percula": dict(common_name="Orange clownfish", sources=src("Amphiprion percula", FB),
  biology="Bright orange clownfish with three white bands bordered by black; very similar to A. ocellaris (usually 10 dorsal-fin spines versus 11).",
  habitat="Lagoons and reef slopes in shallow water, living with host anemones such as Heteractis magnifica and Stichodactyla gigantea.",
  distribution="Southwestern Pacific: northern Great Barrier Reef and New Guinea region east to the Solomon Islands and Vanuatu.",
  diet="Omnivore: algae and zooplankton.",
  behaviour="Each anemone holds a strict size hierarchy: one breeding female, one breeding male and smaller non-breeders.",
  ecological_importance="Mutualist of host anemones; also an important prey fish when young.",
  conservation_status="Least Concern (IUCN). Collected for the aquarium trade.",
  facts="Also called the clown anemonefish. Studies of its larvae show that many young settle on or near their parents' reef."),
 "Chelonia mydas": dict(common_name="Green sea turtle", sources=src("Chelonia mydas", SLB),
  biology="Large sea turtle with a smooth, oval shell about 1 m long; named for the greenish colour of its body fat.",
  habitat="Tropical and subtropical coastal waters: seagrass meadows, reefs and bays; females nest on sandy beaches.",
  distribution="Tropical and subtropical seas of the Atlantic, Indian and Pacific Oceans.",
  diet="Juveniles eat a mix including jellyfish and invertebrates; adults mostly graze seagrass and algae.",
  behaviour="Migrates long distances between feeding areas and nesting beaches; females lay several nests in a season, usually every few years.",
  ecological_importance="Grazing keeps seagrass beds healthy, and eggs carry nutrients from the sea into beach dunes.",
  conservation_status="Listed as Endangered in the IUCN's 2004 global assessment; it has been reassessed since, so check the current IUCN Red List entry.",
  facts="Nest temperature decides hatchling sex, with warmer nests producing more females. Resting turtles can stay underwater for hours."),
 "Hippocampus kuda": dict(common_name="Spotted seahorse", sources=src("Hippocampus kuda", FB),
  biology="Medium-sized seahorse, typically around 17 cm; colour varies from yellow to brown or black, often with small dark spots.",
  habitat="Shallow coastal waters, estuaries, seagrass beds and mangroves; sometimes clings to floating debris.",
  distribution="Indo-West Pacific, from the Indian coast and Southeast Asia to southern Japan and northern Australia.",
  diet="Small crustaceans such as copepods and mysids, sucked in whole.",
  behaviour="Holds on to seagrass or coral with its prehensile tail; pairs bond during the breeding season and the male carries the eggs.",
  ecological_importance="A camouflaged predator of small crustaceans whose survival depends on seagrass, mangrove and coral habitats.",
  conservation_status="Vulnerable (IUCN). All seahorses are listed on CITES Appendix II; threats include the medicine trade, bycatch and habitat loss.",
  facts="Males carry the developing eggs in a brood pouch and give birth. Seahorses have no teeth and no stomach."),
 "Linckia laevigata": dict(common_name="Blue sea star", sources=src("Linckia laevigata", SLB),
  biology="Bright blue sea star with five long cylindrical arms, up to about 30 cm across; colour can also be purple, orange or mottled.",
  habitat="Shallow tropical reefs: reef flats, lagoons, rubble and sand.",
  distribution="Tropical Indo-Pacific, from East Africa across to the western and central Pacific.",
  diet="Detritus, algae and microorganisms on reef surfaces.",
  behaviour="Slow-moving. It can reproduce asexually: a detached arm can regrow into a whole new sea star.",
  ecological_importance="Feeds on detritus and films on rock, taking part in nutrient recycling on the reef.",
  conservation_status="No IUCN Red List category confirmed here; check the IUCN Red List. It is collected for the aquarium and souvenir trade.",
  facts="A single arm can regrow a whole animal. Its colour varies widely between individuals."),
 "Mobula birostris": dict(common_name="Giant oceanic manta ray", sources=src("Mobula birostris", FB),
  biology="The largest ray: disc width commonly 4-5 m and up to about 7 m; dark above, pale below with a spot pattern unique to each animal.",
  habitat="Open ocean and coastal waters, visiting reef cleaning stations and areas where plankton-rich water wells up.",
  distribution="Tropical, subtropical and some temperate waters of the Atlantic, Indian and Pacific Oceans.",
  diet="Filter-feeds on zooplankton such as krill and copepods, swimming with its mouth open.",
  behaviour="Often solitary, sometimes gathering to feed or be cleaned; migratory, and females usually give birth to a single pup at a time.",
  ecological_importance="A large plankton feeder that moves energy from plankton to larger predators; also valuable for dive tourism.",
  conservation_status="Endangered (IUCN). Threats include fishing for gill plates, bycatch and very slow reproduction; CITES Appendix II.",
  facts="Individuals are identified from photographs of their belly spots. It was recognised as a separate species from the reef manta (M. alfredi) in 2009."),
 "Octopus vulgaris": dict(common_name="Common octopus", sources=src("Octopus vulgaris", SLB),
  biology="Medium-large octopus with a mantle up to about 25 cm and arms up to about 1 m; skin changes colour and texture. Lives 1-2 years.",
  habitat="Rocky and coral reef bottoms and seagrass, from shallow water to about 200 m, sheltering in dens.",
  distribution="Eastern Atlantic and Mediterranean to the western Atlantic; the name has long been used for a complex of similar species worldwide, so records outside these areas need care.",
  diet="Carnivore: crabs, lobsters, bivalves, snails and fish.",
  behaviour="Solitary and mostly active at dusk and night; learns and solves problems. Females guard their eggs and die after they hatch.",
  ecological_importance="Both predator and prey: it controls crustacean and mollusc numbers and is eaten by fish, eels and marine mammals; also heavily fished.",
  conservation_status="Least Concern (IUCN); heavily fished in many regions.",
  facts="It has three hearts and blue, copper-based blood. It can change colour and skin texture in a fraction of a second."),
 "Paracanthurus hepatus": dict(common_name="Blue tang", sources=src("Paracanthurus hepatus", FB),
  biology="Royal-blue surgeonfish with a black palette-shaped marking and a yellow tail, up to about 30 cm; a sharp spine sits at the base of the tail.",
  habitat="Coral-rich reef slopes and lagoons; juveniles shelter in branching corals.",
  distribution="Indo-Pacific, from East Africa east to Samoa, north to southern Japan.",
  diet="Mainly zooplankton, with some algae.",
  behaviour="Juveniles stay close to branching coral; adults often form groups that feed in the water above the reef.",
  ecological_importance="A plankton feeder that links open-water food to the reef; its young depend on branching coral.",
  conservation_status="Least Concern (IUCN). Heavily collected for the aquarium trade.",
  facts="Its looks inspired the character Dory in Finding Nemo. Surgeonfish are named for the scalpel-like spines near their tail."),
 "Pomacanthus imperator": dict(common_name="Emperor angelfish", sources=src("Pomacanthus imperator", FB),
  biology="Adults are blue with bright yellow stripes and a dark blue-edged eye mask, up to about 40 cm; juveniles are dark blue with white and pale blue rings.",
  habitat="Coral-rich lagoons and outer reefs, often near caves and crevices.",
  distribution="Indo-Pacific, from the Red Sea and East Africa east to Hawaii and the Tuamotus.",
  diet="Mainly sponges and tunicates, with algae and some plankton.",
  behaviour="Territorial: a male commonly holds a home range shared with several females.",
  ecological_importance="Grazes sponges and other reef-surface life, helping shape the reef community.",
  conservation_status="Least Concern (IUCN).",
  facts="Juveniles look very different from the striped adults. The change happens as the fish grows."),
 "Pterois volitans-miles complex": dict(common_name="Lionfish (red lionfish / devil firefish)", sources=src("Pterois volitans", FB) + src("Pterois miles", FB),
  biology="Banded red-brown and white fish with feathery pectoral fins and long venomous dorsal spines, up to about 40 cm. The two species look so alike they cannot be told apart reliably from photos.",
  habitat="Coral and rocky reefs, lagoons, seagrass, mangroves and artificial structures such as wrecks, from shallow water to deeper reef.",
  distribution="Native to the Indo-Pacific (P. volitans) and Indian Ocean and Red Sea (P. miles). Invasive in the western Atlantic, Caribbean and Gulf of Mexico, and P. miles in the Mediterranean.",
  diet="Ambush predator of small fishes and crustaceans, swallowed whole.",
  behaviour="Hunts mainly at dusk and night, herding prey into a corner with its fins; the venomous spines are used in defence. Breeds frequently.",
  ecological_importance="Where invasive, it eats many young native reef fish and competes with native predators, so it is controlled by culling and fishing.",
  conservation_status="Both species are Least Concern (IUCN); in the invaded range they are managed as invasive.",
  facts="The Atlantic invasion is widely thought to have started with aquarium releases off Florida in the 1980s. Their spines give a painful sting, so never handle them."),
}
# the two individual species (used only if the classes are ever split again)
for sp, region in (("Pterois volitans", "Native to the Indo-Pacific; invasive in the western Atlantic, Caribbean and Gulf of Mexico."),
                   ("Pterois miles", "Native to the Indian Ocean and Red Sea; invasive in the Mediterranean.")):
    d = dict(D["Pterois volitans-miles complex"]); d.update(
        common_name="Red lionfish" if sp.endswith("volitans") else "Devil firefish",
        sources=src(sp, FB), distribution=region, conservation_status="Least Concern (IUCN).",
        biology="Banded lionfish with feathery pectoral fins and long venomous dorsal spines; very similar to its relative in the genus Pterois.")
    D[sp] = d

FIELDS = ["common_name", "biology", "habitat", "distribution", "diet", "behaviour",
          "ecological_importance", "conservation_status", "facts", "sources"]


def fill(entry, new):
    for f in FIELDS:
        cur = entry.get(f)
        if not cur or "STARTER TEXT" in str(cur):
            entry[f] = new[f]
    return entry


def load(path):
    return json.loads(path.read_text(encoding="utf-8-sig")) if path.exists() else {}


def main():
    data_dir = Path("data")
    if not data_dir.exists():
        raise SystemExit("Run this from your project folder (the one containing the data and app folders).")
    backup = Path("backup_species_info"); backup.mkdir(exist_ok=True)
    for p in (data_dir / "species_info.json", data_dir / "species_info_groups.json", Path("app/services/knowledge.py")):
        if p.exists(): shutil.copy(p, backup / p.name)

    info_p, grp_p = data_dir / "species_info.json", data_dir / "species_info_groups.json"
    info, groups = load(info_p), load(grp_p)
    for name, new in D.items():
        target = groups if "complex" in name else info
        target[name] = fill(target.get(name, {}), new)
    for path, obj in ((info_p, info), (grp_p, groups)):
        path.write_text(json.dumps(obj, indent=2, ensure_ascii=False), encoding="utf-8")
    print(f"Species information filled in for {len(D)} entries.")

    kn = Path("app/services/knowledge.py")
    text = kn.read_text(encoding="utf-8")
    anchor = '        "conservation_status": cur.get("conservation_status"),\n'
    if '"distribution": cur.get(' in text:
        print("knowledge.py already passes the extra fields.")
    elif anchor in text:
        add = ('        "distribution": cur.get("distribution"),\n        "diet": cur.get("diet"),\n'
               '        "behaviour": cur.get("behaviour"),\n        "facts": cur.get("facts"),\n')
        kn.write_text(text.replace(anchor, anchor + add), encoding="utf-8")
        print("Updated app/services/knowledge.py.")
    else:
        print("Could not patch app/services/knowledge.py automatically - tell me and I will give you the exact lines.")
    print("Restart the backend, then hard-refresh the app (Ctrl+Shift+R).")


main()
