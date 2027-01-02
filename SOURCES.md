# Data and photo credits

The map, walking paths, publications and photographs have different sources. The credits below apply to the app, its screenshots and the [feature videos](docs/demos/README.md).

## Route and local map

* [Toerisme Oost-Vlaanderen / Routen, Het Leen fietsroute](https://www.routen.be/het-leen-fietsroute) and [original GPX](https://www.routen.be/route/5069/download/gpx). The cycling file is downloaded directly from Routen during [local setup](Tools/prepare-route.py). The file stays outside Git. The downloadable iPhone build contains the prepared track for offline use. See [East Flanders tourism’s GPX sharing guidance](https://toerismeoostvlaanderen.be/wandelen-fietsen/onze-wandel-en-fietsproducten/kant-en-klare-routes). The setup command rotates the loop’s 112 track points, including the closing point, to begin at 98. The 14 junctions retain their order. The green line shows the supplied geometry, including its simplifications. The access path is separate.
* Map data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright). The following derived databases are available under the [Open Database License 1.0](https://opendatacommons.org/licenses/odbl/1-0/). Coordinates for local pins also come from OpenStreetMap.
  * [Eeklo](HetLeen/Offline/Eeklo.pmtiles), [Gent](Maps/Gent.pmtiles) and [Mechelen](Maps/Mechelen.pmtiles) use the [Geofabrik Belgium extract](https://download.geofabrik.de/europe/belgium.html) dated 30 December 2026 at 21:21:26 UTC. The [generation script](Tools/build-maps.py) clips, classifies and simplifies the data. Cycling and walking networks come from mapped route relations and junction tags. See [map coverage and layer definitions](Maps/README.md).
  * [Places.json](HetLeen/Offline/Places.json) lists settlement centres from those three offline map packs. [Rebuild the place index](Tools/build-places.py) after replacing a pack.
  * The offline planning graphs in `HetLeen/Offline/Builder*.bin` and the local road and place index in `GuideIndex.json` are derived from the same Geofabrik extracts. [Build the routing graphs](Tools/build-routing.py) and [rebuild the guide index](Tools/build-cues.py) from the Eeklo, Gent and Mechelen extracts. The street names are approximate matches to the Het Leen GPX.
  * The original [Eeklo landscape](HetLeen/Offline/Countryside.json), [Walk.gpx](HetLeen/Offline/Walk.gpx) and [Spoorwegpad.gpx](HetLeen/Offline/Spoorwegpad.gpx) use the extract dated 29 December 2026 at 21:22:51 UTC. The approach follows part of [way 231068309](https://www.openstreetmap.org/way/231068309). It begins on Spoorwegpad, about 41 m in a straight line from the rental pin. The first few steps across the square are untracked.
* [cycle.travel](https://cycle.travel/help/mapping/openstreetmap_about) is an inspiration for the riding view. The app uses its own [map style](HetLeen/VectorStyle.swift) and builds local maps from OpenStreetMap data. It does not use cycle.travel tiles or routing services.
* [Provincie Oost-Vlaanderen park map](https://dms.oost-vlaanderen.be/download/8c83ff9e-8196-45a1-a92a-257f514e7faf/plattegrond%20Het%20Leen%20basiskaart.pdf) and [Kabouterpad walking sheet from Provinciaal domein Het Leen / RouteYou](https://dms.oost-vlaanderen.be/download/4c33d92f-6850-49f3-8913-74ad857e7f46/het-leen-kabouterpad-routeyou.pdf) open as links to the province’s original documents. The repository contains no copies of the PDFs. The purple overlay is an independent reconstruction on connected OSM paths starting at cycling 57 / walking 10. It follows the guide via walking 11, the ponds and the arboretum. Field signage and the official sheet take precedence.

## Renderer and fonts

* [MapLibre Native for iOS 7.2.0](https://github.com/maplibre/maplibre-native/releases/tag/ios-v7.2.0) renders the offline vector tiles. The [setup script](Tools/prepare-maplibre.sh) fetches the dynamic XCFramework and checks the archive before installation. The app includes the [BSD 2-Clause license and copyright notices](HetLeen/Offline/MapLibre-LICENSE.txt).
* Map labels use selected [Noto Sans Regular glyph ranges](HetLeen/Offline/Fonts/Noto) from [MapLibre’s demo tiles](https://demotiles.maplibre.org/font/Noto%20Sans%20Regular/0-255.pbf). Copyright 2022 The Noto Project Authors. The [SIL Open Font License 1.1](HetLeen/Offline/Fonts/OFL.txt) is included with the glyphs. See the [upstream font license](https://github.com/google/fonts/blob/main/ofl/notosans/OFL.txt).
* The route editor and bike parking picker use Apple Maps via MapKit. The repository contains no Apple map tiles.

## Local references

* [Park access and holiday hours](https://oost-vlaanderen.be/ontspannen/recreatiedomeinen/het-leen/praktisch/openingsuren-en-toegang.html), [cycling rules](https://oost-vlaanderen.be/ontspannen/recreatiedomeinen/het-leen/ontspannen/lopen-en-fietsen.html), [tower](https://oost-vlaanderen.be/ontspannen/recreatiedomeinen/het-leen/bos-en-arboretum/bezoekerscentrum.html) and [park walks](https://oost-vlaanderen.be/ontspannen/recreatiedomeinen/het-leen/ontspannen/wandelen.html).
* [Kwadenbos](https://www.npmeetjesland.be/natuurgebied/bellebargiebos-kwadebossen/), [Beirtjesbrug area](https://inventaris.onroerenderfgoed.be/themas/3851), [De Lieve](https://www.meetjesland.be/de-reiger-fietsroute).
* [Blue-bike locations](https://blue-bike.be/locaties/), [rental help](https://blue-bike.be/help/) and [prices](https://blue-bike.be/tarieven/). Availability and fees are checked separately in Blue-bike.
* [De Bosserie hours](https://www.debosserie.be/contact), [menu](https://www.debosserie.be/menu), [Brasserie Middenstandshuis](https://brasserie-middenstandshuis.be/). Opening hours, road works and access can change.

## Photographs

The app's **Map settings → Maps & photo credits** page and [Photos.json](HetLeen/Offline/Photos.json) include source URLs, creators, licenses and modifications. Resized, compressed photographs and their crops remain under the indicated licenses. The same credits apply to photographs in the screenshots and videos.

* [Lembeekse Bossen - november 2018 (01)](https://commons.wikimedia.org/wiki/File:Lembeekse_Bossen_-_november_2018_(01).jpg) — Spotter2, [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0).
* [De Lieve nabij terbeke in Beke (Lievegem)](https://commons.wikimedia.org/wiki/File:De_Lieve_nabij_terbeke_in_Beke_(Lievegem).jpg) — Spotter2, [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0).
* [De Beirtjesbrug in Waarschoot in 2016](https://commons.wikimedia.org/wiki/File:De_Beirtjesbrug_in_Waarschoot_in_2016.jpg) — Spotter2, [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0).
* [Lieve en Schipdonk - Stoktevijver - Zomergem](https://commons.wikimedia.org/wiki/File:Lieve_en_Schipdonk_-_Stoktevijver_-_Zomergem.jpg) — Spotter2, [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0).
* [Dreef - Het Leen - Eeklo - 2022](https://commons.wikimedia.org/wiki/File:Dreef_-_Het_Leen_-_Eeklo_-_2022.jpg) — Spotter2, [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0).
* [Uitkijktoren - Het Leen - Eeklo - 2026](https://commons.wikimedia.org/wiki/File:Uitkijktoren_-_Het_Leen_-_Eeklo_-_2026.jpg) — Spotter2, [CC0](https://creativecommons.org/publicdomain/zero/1.0/deed.en).
* [Eeklo Dam Het Leen vijver - 227719 - onroerenderfgoed](https://commons.wikimedia.org/wiki/File:Eeklo_Dam_Het_Leen_vijver_-_227719_-_onroerenderfgoed.jpg) — Nele Vanmaele · Onroerend Erfgoed, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0).

## Landmarks

The nine optional landmarks use the public [Inventaris Onroerend Erfgoed](https://inventaris.onroerenderfgoed.be/) records of Agentschap Onroerend Erfgoed, consulted 2 January 2027. Each pin represents the centre of the site's mapped extent, converted from Belgian Lambert 72 to WGS84. Public access points can differ. The app measures distances from the supplied GPX and includes original English and Ukrainian descriptions.

- [Oostveldkerk](https://inventaris.onroerenderfgoed.be/erfgoedobjecten/47941) and [Villa des Acacias](https://inventaris.onroerenderfgoed.be/erfgoedobjecten/47643) in Eeklo.
- [Onze-Lieve-Vrouw-ten-Hove](https://inventaris.onroerenderfgoed.be/erfgoedobjecten/33268), [Bevende Hazelaar](https://inventaris.onroerenderfgoed.be/erfgoedobjecten/131580), [Bauwens mill](https://inventaris.onroerenderfgoed.be/erfgoedobjecten/33243) and [the war memorial](https://inventaris.onroerenderfgoed.be/erfgoedobjecten/212481) in Waarschoot.
- [De Schepper villa and brewery](https://inventaris.onroerenderfgoed.be/erfgoedobjecten/33232), [Sint-Mauruskerk](https://inventaris.onroerenderfgoed.be/erfgoedobjecten/33694) and [Hoeve De Haven](https://inventaris.onroerenderfgoed.be/erfgoedobjecten/33235) near Beke. The former church also documents its [history and current use](https://www.bekekerk.be/historiek/).
