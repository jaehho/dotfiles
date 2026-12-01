# Question notebooks

Read this when you write or restructure a question notebook. SKILL.md has the rules that always apply.

A question notebook presents the answer to one question, two at most. The usual order: Introduction (the question, then the background with the expectations), Data, one section per analysis. A notebook has no Discussion, Limitations or Open questions section. The Introduction's parts, and each section's reading of its result, are offered in the reply first (SKILL.md, step 3); the rules below say how to write the parts the user takes.

- **Question**: one plain sentence, no definitions or notation, and the only question the opening poses.
- **Background**: only what bears on the question, in a few sentences. A method or body of work that takes longer to explain goes in a primer (SKILL.md, Layout), and the background says what the question takes from it, linked to the primer's section. Each exclusion or data quirk the analysis handles gets one sentence saying where it comes from. Whether a claim is quoted, paraphrased or left out follows the citations reference. A claim the notebook cannot test becomes an open question.
- **Expectations** come before the methods and are stated as posed. An expectation says what the data would look like without the effect, and why; do not assume a distribution family without a reason. A post-hoc finding is reported as found, not dressed as an expectation.
- **Exclusions.** Define the objects of study as broadly as the question allows. Apply an exclusion after the first result and show its effect beside the unfiltered version. Where a filter decides which records count, run the main analysis on the records the question is about, and show the unfiltered version beside it where it changes the conclusion.
- **Analysis sections** are named for what they show ("Which runs disagree"), not "Results", and headings are plain: no dates, "Hypothesis", or planned/exploratory labels. An exploration that changed a decision gets its own section before the method it motivated.
- **Reading a result.** The section that shows a pattern states it qualitatively, says which expectation it bears on, and says once what else could produce it and what it does not show. Check each claim against the rendered output: a table or figure you did not look at is not evidence. An **open question** is an issue in the project's tracker, with a test and the outcome that would refute it; the notebook does not cite it.
- When a result changes, revise the notebook in place so it says what is now thought; git keeps what it said before. A new question is a new notebook.
- Write in any order while developing; reread top to bottom at each commit and reorder for the reader.
