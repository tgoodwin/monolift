# Primary paper sources

This catalog identifies the selected PDFs retained in Git for direct reference in research sessions. The larger `inspiration/` collection remains a local, ignored literature cache. These two files already existed locally; they were verified and selected for version control on October 14, 2026, without modifying their contents.

## Citation convention

Use the stable key below together with a section and PDF page number, for example `monolift-plos25, §2.1, PDF p. 2`. PDF pages are numbered from 1, independent of printed proceedings page numbers. Link to the local PDF for repository notes and use the DOI for publication references. Date prefixes belong on research-session notes, not on paper filenames.

Keep source metadata here, download locations in [the acquisition manifest](../manifest.yaml), and interpretations in the [topic indexes](README.md). The existing [Monolift and closest comparisons](01-monolift-core.md) index contains earlier reading notes; consult the PDFs to substantiate new claims. This catalog does not revalidate those earlier interpretations.

## monolift-plos25

**Monolift: Automating Distribution With the Tools You Have at Home**

Tim Goodwin, Esteban Ramos, Andi Quinn, and Lindsey Kuper. PLOS 2025. 8 pages.

- [Repository PDF](../../../inspiration/papers/monolift-plos25.pdf)
- [Searchable text](../../../inspiration/papers/monolift-plos25.txt)
- [Publication DOI](https://doi.org/10.1145/3764860.3768327)
- [Author-hosted download listed in the manifest](https://users.soe.ucsc.edu/~lkuper/papers/monolift-plos25.pdf)
- Manifest ID: `001`.
- Role: the workshop paper underlying Monolift; primary reference for its original framing, abstractions, and evaluation.
- SHA-256: `713a7abda2e9267b68151a9488ddc9855ab461750f88694d857a3938c5c15543`.

## ignis-pldi19

**Ignis: Scaling Distribution-Oblivious Systems with Light-Touch Distribution**

Nikos Vasilakis, Ben Karel, Yash Palkhiwala, John Sonchack, André DeHon, and Jonathan M. Smith. PLDI 2019. 17 pages, proceedings pages 1010–1026.

- [Repository PDF](../../../inspiration/papers/ignis-pldi19.pdf)
- [Searchable text](../../../inspiration/papers/ignis-pldi19.txt)
- [Publication DOI](https://doi.org/10.1145/3314221.3314586)
- [Author-hosted download](https://nikos.vasilak.is/p/ignis:pldi:2019.pdf)
- Manifest ID: `102`.
- Role: a central comparison for automated distribution and developer-specified distribution semantics in the refocused research agenda.
- SHA-256: `e8e932a7fe7f878becc39472cf78fff8f580d37406e9108207a7dfeb57771023`.

## Text extraction

The adjacent `.txt` files are generated reading aids. Poppler's default reading order handles the papers' columns better for sequential reading than fixed-layout extraction. Form-feed characters (`\f`) retain PDF page boundaries: the first segment is PDF page 1. Both extracts retain the expected page counts (8 and 17).

Regenerate from the repository root with:

```sh
pdftotext inspiration/papers/monolift-plos25.pdf inspiration/papers/monolift-plos25.txt
pdftotext inspiration/papers/ignis-pldi19.pdf inspiration/papers/ignis-pldi19.txt
```

Search the extracts with `rg -n`. For durable citations, use the paper key, section, and PDF page rather than extracted-text line numbers. The PDFs remain authoritative: check figures, tables, equations, and exact quotations there because text extraction can lose layout, symbols, and reading order. Regenerate extracts rather than hand-editing them.

## Adding primary references

Retain one PDF per selected version under `inspiration/papers/`, using a stable descriptive key such as `name-venueYY`. Add an exact allowlist entry in `.gitignore`, a catalog entry with bibliographic metadata and checksum, and an acquisition-manifest entry if one does not exist. Do not unignore the entire literature cache. If a different version is needed, identify it explicitly rather than silently replacing the cited bytes.
