// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import SlicerKitConformance
import Testing

/// abi/schemas/catalog.schema.json, with a valid example of everything an engine can list.
@Suite("The catalog's schema")
struct CatalogSchemaTests {
    /// A printer that stands for two models and whose bed starts at 5 mm, with every field.
    static let example = """
        {
          "printers": [
            {
              "id": "Acme/Acme Cube 0.4",
              "name": "Acme Cube 0.4 nozzle",
              "vendor": "Acme",
              "model": "Cube",
              "other_model_names": ["Cube+"],
              "nozzle_diameter": 0.4,
              "bed_outline": [[5, 0], [230, 0], [230, 235], [5, 235]],
              "printable_height": 250,
              "thumbnails": [
                { "width": 96, "height": 96, "format": "png" },
                { "width": 300, "height": 300, "format": "jpg" }
              ],
              "default_process": "Acme/0.20mm Standard",
              "default_filament": "Acme/Acme PLA"
            }
          ],
          "processes": [
            { "id": "Acme/0.20mm Standard", "name": "0.20mm Standard", "vendor": "Acme", "compatible_printers": ["Acme/Acme Cube 0.4"] }
          ],
          "filaments": [
            { "id": "Acme/Acme PLA", "name": "Acme PLA", "vendor": "Acme", "material": "PLA", "compatible_printers": null }
          ]
        }
        """

    @Test("The example is valid, and so is a list from an engine that says only what's required")
    func valid() {
        #expect(ABISchemas.problems(Self.example, against: "catalog") == [])
        #expect(ABISchemas.problems(#"{"printers":[{"id":"a","name":"A","vendor":"V"}],"processes":[],"filaments":[{"id":"f","name":"F"}]}"#,
                                    against: "catalog") == [])
        #expect(ABISchemas.problems("""
            {"printers":[{"id":"a","name":"A","vendor":"V","other_model_names":null,"bed_outline":null,"printable_height":null,"thumbnails":null}],
             "processes":[],"filaments":[{"id":"f","name":"F","material":null}]}
            """, against: "catalog") == [])
        #expect(ABISchemas.problems(#"{"printers":[{"id":"a","name":"A","vendor":"V","thumbnails":[]}],"processes":[],"filaments":[]}"#,
                                    against: "catalog") == [])
    }

    @Test("A field that's there has to make sense", arguments: [
        (#""bed_outline": [[5, 0], [230, 0], [230, 235], [5, 235]]"#, #""bed_outline": [[5, 0], [230, 235]]"#),
        (#""bed_outline": [[5, 0], [230, 0], [230, 235], [5, 235]]"#, #""bed_outline": [[5], [230, 0], [230, 235]]"#),
        (#""bed_outline": [[5, 0], [230, 0], [230, 235], [5, 235]]"#, #""bed_outline": "5x0,230x0,230x235,5x235""#),
        (#""printable_height": 250"#, #""printable_height": "250""#),
        (#""printable_height": 250"#, #""printable_height": -1"#),
        (#""format": "jpg""#, #""format": "JPG""#),
        (#""width": 96, "#, ""),
        (#""width": 96"#, #""width": 0"#),
        (#"["Cube+"]"#, #"[""]"#),
        (#""material": "PLA""#, #""material": """#),
        (#""material": "PLA""#, #""material": ["PLA"]"#),
    ])
    func invalid(right: String, wrong: String) {
        #expect(Self.example.contains(right))
        let changed = Self.example.replacingOccurrences(of: right, with: wrong)
        #expect(ABISchemas.problems(changed, against: "catalog").count == 1, "\(wrong)")
    }
}
