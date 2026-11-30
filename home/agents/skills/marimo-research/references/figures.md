# Figures: base look, selectable figures, schematics

Read the section you need; `SKILL.md` has the rules that always apply.

## Contents

- Base look
- Selectable figures
- Schematics
- Figures from papers

## Base look

Set it once in the setup cell, so a plot states only what its data needs. Take the colors from the project's palette.

```python
CATEGORY_COLORS = {"a": "#rrggbb", "b": "#rrggbb"}

plt.rcParams.update(
    {
        "axes.prop_cycle": cycler(color=list(CATEGORY_COLORS.values())),
        "axes.spines.top": False,
        "axes.spines.right": False,
        "legend.frameon": False,
        "figure.constrained_layout.use": True,
    }
)


@alt.theme.register("lab", enable=True)
def lab_theme() -> alt.theme.ThemeConfig:
    return alt.theme.ThemeConfig(
        {
            "config": {
                "view": {"stroke": "transparent"},
                "range": {"category": list(CATEGORY_COLORS.values())},
            }
        }
    )


template = go.layout.Template(pio.templates["simple_white"])
template.layout.colorway = list(CATEGORY_COLORS.values())
pio.templates["lab"] = template
pio.templates.default = "lab"
```

## Selectable figures

When a reader would ask "which points are those?", make the figure selectable and show the selection in the next cell.

| need | use | notes |
|---|---|---|
| altair look, tooltips, legend clicks, one chart | `mo.ui.altair_chart(chart, chart_selection="interval")` (or `"point"`); `.value` is the selected rows | layered chart: put an explicit `alt.selection_interval` on one layer and read `chart.apply_selection(df)`. Faceted chart: a brush in one panel filters every panel's data, so use one widget per panel. Never enable the vegafusion transformer; it silently turns selection off. Ids above 2^53 go in chart data as strings |
| matplotlib look (shading, annotations, log axes), region selection | `mo.ui.matplotlib(ax)`: drag a box, shift-drag a lasso; `.value.get_mask(x, y)` on the arrays that were plotted | one axes per widget; no hover or click. Several panels: one figure per panel, collected in a `mo.ui.dictionary` and laid out with `mo.hstack` and `mo.vstack` |
| 3D, WebGL point clouds, click and box on subplots | `mo.ui.plotly(fig)`; `.value` lists points with `curveNumber` and `pointIndex` | the reader must pick the box-select tool before dragging |

```python
# One cell builds the widgets, one lays them out,
# and a later cell reads the selections.
_widgets = {}
for _group in groups:
    _fig, _ax = plt.subplots()
    _ax.scatter(data[_group]["x"], data[_group]["y"])
    _widgets[_group] = mo.ui.matplotlib(_ax)
    plt.close(_fig)
panels = mo.ui.dictionary(_widgets)
mo.hstack([panels[_group] for _group in groups])
```

- Build the mask from the same arrays the figure plotted; store jittered coordinates in the frame so the plotted and the selected positions agree.
- The selection cell starts with `mo.stop(not widget.value, mo.md("_Nothing selected._"))` and ends with the selected rows as a table.

## Schematics

A definition that compares two quantities or describes a structure (an aggregation, a graph motif, a pipeline) is easier with a small schematic next to it.

- Keep it simple and accurate: one idea, only the parts that idea needs, and nothing drawn wrong, an example's facts included: if the real type of interest is a VPN, so is the example's. Where the real geometry cannot be drawn accurately, plot the real data or say it in words instead of drawing a simplified, wrong picture. In a series of panels, such as the steps of a pipeline, each panel draws only what its step reads, and a name means one thing in every panel: a unit keeps its name from panel to panel, and no two units, types or variables share a name, whatever the case (no type W beside the variable w, no type C beside the cutoff c).
- Choose the tool by what the picture must get right. **mermaid** (`mo.mermaid`) for flow and process, where automatic layout is fine and the text source is the point. **manim** when the schematic should look designed and geometry carries meaning: nodes, arrows as wide as their weight, LaTeX labels, a legend. **matplotlib** when the picture is a plot with computed geometry. mermaid reorders nodes and routes edges on its own. Render once and look before keeping any of them.
- Build the example input in the cell and compute the labels with the notebook's own functions, so the picture cannot disagree with the code. Pick example values that make the distinction visible: the case where two definitions disagree, or where excluded context would change the answer. Name the example's quantities with variables (w(A, X) for the synapses from A onto X), not numbers a reader would take for data, and write each test and share in them.
- Show the context the definition leaves out, not only what it counts: units of another class, contacts it ignores, a unit that connects to several targets, and the whole that a share divides by. Use the fewest units that can carry all of that, but at least two of anything that can come in many: the cells of a type, the types of a superclass, the cells with no type, and each group a step keeps or drops (two cells on the left, not one). Where members of a group can differ in what the step reads, let the drawn ones differ, in order (three, two, one and none of a cell's synapses in the region). Members of one kind come in equal numbers unless the number is the point. When a step needs what an earlier step dropped, such as the cells a total of input counts, draw those in a style of their own that marks them as context (a dashed box that says why they are there).
- Draw a hierarchy by nesting, a container for each level (a cell in its type, a type in its superclass), and draw a property at its level: a superclass such as VPN is a box around types, not a type beside them. Draw a level only in a panel whose step reads it, and draw the level a step reads: a type as one square where it reads types (a label, a type's share), and its cells where it reads cells (a side, a cell's synapses).
- Order the parts by what the step does: what it keeps first (top or left), then what it drops, in the order its test reads, and the same parts in the same order in every panel. Order the targets so that arrows don't cross.
- When a part that matters would be too small to see, draw it not to scale, keep its order against the cutoff, and say "not to scale" in the panel.
- Each kind of mark (a color, a shape, a line style, an edge) means one thing, the same in every diagram of the notebook, and a legend says what; for a definition or filter, what it keeps is colored and what it leaves out is gray. Decide what a new kind of diagram's nodes and edges mean before drawing it. Beside each thing a step judges, write the value its test reads, for what it keeps as well as what it drops (right beside the kept cells as well as left beside the dropped), unless the name of its box, or its arrows (for a floor on synapses), already says it.
- Follow it with a one-line interpolated caption that says what the schematic shows.
- A manim still follows the manim skill (Stills); show its PNG with `mo.image`.

## Figures from papers

Take the copy with the most detail, even when getting it needs the user's hands. Try these in order, and keep the first that is not beaten by a later one:

1. The published PDF of the version the notebook cites, from Zotero. `pdfimages -list -f P -l P` gives each embedded image's pixel size and ppi, and text and lines drawn as vectors are sharp at any resolution. `zotero_get_page_layout` gives the figure's box; render it at the embedded images' ppi (600 dpi when the figure is mostly vector) with `pdftoppm -png -r R -f P -l P -x X -y Y -W W -H H`, the normalized box times the page size in pixels at R. `pdfimages` alone extracts only the embedded rasters and misses vector art and labels.
2. The publisher's full-size figure file, when it has more pixels at the figure's printed width than the PDF embeds, in a lossless format (TIFF, PNG) where the page offers one. Most publisher hosts and PubMed Central block scripts; then give the user the figure's page URL and the path to save it at, and wait for the file.
3. PubMed Central's figure image, then the preprint's figure, then a 300 dpi render of a scanned or downsampled PDF.

Compare two candidates by looking at the same small text in each at one scale. Crop the panels the notebook needs from the chosen copy; panels that do not sit side by side may be cropped separately and stacked, and the credit names the panels.

- Credit an embedded figure under the image: authors, year, figure and panel, and a link. A notebook published openly embeds only figures whose license allows reuse (for example CC BY) and links to the others; one kept within a lab may embed any.
- Keep the file where the project keeps such files, named for the paper and figure, with its source URL and license recorded.
