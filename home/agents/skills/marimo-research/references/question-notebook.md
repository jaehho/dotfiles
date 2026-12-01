# Question notebooks

Read this when you write or restructure a question notebook. SKILL.md has the rules that always apply.

A question notebook presents the answer to one question, two at most, in the order of a paper that gives its results first: the title and a paragraph on what the notebook shows; the question as the first heading, with the answer right under it; one section per result; then the methods the results sections leave out; and Data last. marimo runs a cell after the cells it reads, wherever they sit, so the data cells can follow the results that use them. A notebook has no Introduction, Background, Expectations, Discussion, Limitations or Open questions section. The answer, and each section's reading of its result, are offered in the reply first (SKILL.md, step 3); the rules below say how to write the parts the user takes.

- **Question**: one plain sentence, no definitions or notation, and the only question the opening poses.
- **Answer**: right under the question, the figure or the few sentences that answer it, with the main limit on that answer; it is written once the results sections exist.
- **Exclusions.** Define the objects of study as broadly as the question allows. Apply an exclusion after the first result and show its effect beside the unfiltered version. Where a filter decides which records count, run the main analysis on the records the question is about, and show the unfiltered version beside it where it changes the conclusion.
- **Results sections** are each headed by their result as a statement ("Runs from the second rig disagree"), not by a topic or "Results", with the figure that supports it right under the heading, as Mensh & Kording (2017) give results as statements supported by figures. Headings are plain: no dates, "Hypothesis", or planned/exploratory labels. A check that settled a choice goes with the method it settled, after the results.
- **Reading a result.** The section that shows a pattern states it qualitatively and says once what else could produce it and what it does not show. Check each claim against the rendered output: a table or figure you did not look at is not evidence. An **open question** is an issue in the project's tracker, with a test and the outcome that would refute it; the notebook does not cite it. A claim the notebook cannot test becomes one.
- When a result changes, revise the notebook in place so it says what is now thought; git keeps what it said before. A new question is a new notebook.
- Write in any order while developing; reread top to bottom at each commit and reorder for the reader.
