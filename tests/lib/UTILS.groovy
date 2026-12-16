// Helper functions for pipeline tests

class UTILS {

    public static def getAssertions = { Map args ->
        // Mandatory, as we always need an outdir
        def outdir = args.outdir

        // Get scenario and extract all properties dynamically
        def scenario = args.scenario ?: [:]

        // Pass down workflow for std capture
        def workflow = args.workflow

        // These strings are not stable and should be ignored
        def snapshot_ignore_list = [
            "Creating env using",
            "Failed to render execution",
            "Pulling Singularity image",
            "Staging foreign file",
            "Unrecognized config option 'manifest.diagram'",
        ]

        // stable_name: All files + folders in ${outdir}/ with a stable name
        def stable_name = getAllFilesFromPath(outdir, includeDir: true, ignore: ['pipeline_info/*.{html,json,txt}'])
        // stable_content: All files in ${outdir}/ with stable content
        def stable_content = getAllFilesFromPath(outdir, relative: false, ignoreFile: 'tests/.nftignore')
        // bam_files: All bam files
        def bam_files = getAllFilesFromPath(outdir, relative: false, include: ['**/*.bam'])

        def assertion = []

        if (!scenario.failure) {
            assertion.add(workflow.trace.succeeded().size())
            assertion.add(removeFromYamlMap("${outdir}/pipeline_info/nf_core_fastquorum_software_mqc_versions.yml", "Workflow") ?: 'No versions')
        }

        // At least always pipeline_info/ is created and stable
        assertion.add(stable_name)

        if (!scenario.stub) {
            assertion.add(stable_content.isEmpty() ? 'No stable content' : stable_content)
            assertion.add(bam_files.isEmpty() ? 'No BAM files' : bam_files.collect { file -> file.name + ":md5," + bam(file.toString()).readsMD5 })
        }

        // Capture WARN lines from stdout and stderr, plus the lines matching snapshot_include
        // Both ignore the strings in snapshot_ignore_list
        def filter_args = [ignore: snapshot_ignore_list]
        def workflow_std = workflow.stderr + workflow.stdout

        assertion.add(filterNextflowOutput(workflow_std, filter_args + [include: ["WARN"]]) ?: "No warnings")

        if (scenario.snapshot_include) {
            assertion.add(filterNextflowOutput(workflow_std, filter_args + [include: [scenario.snapshot_include]]) ?: "No content")
        }

        return assertion
    }

    public static def getTest = { scenario ->
        // Returns the closure that runs one scenario and snapshots its assertions
        return {
            tag "pipeline"
            tag "pipeline_fastquorum"

            def run_options = [scenario.stub ? "-stub" : null, scenario.options].findAll()
            if (run_options) {
                options run_options.join(" ")
            }

            // Add automatic failure tag if it's a scenario supposed to fail
            if (scenario.failure) {
                tag "failure"
            }

            when {
                params {
                    // Mandatory, as we always need an outdir
                    outdir = "${outputDir}"
                    // Apply scenario-specific params
                    scenario.params.each { key, value ->
                        delegate."$key" = value
                    }
                }
            }

            then {
                // Assert failure/success, and fails early so we don't pollute console with massive diffs
                if (scenario.failure) {
                    assert workflow.failed
                } else {
                    assert workflow.success
                }
                assert snapshot(
                    // All assertions based on the scenario
                    *UTILS.getAssertions(
                        outdir: params.outdir,
                        scenario: scenario,
                        workflow: workflow
                    )
                ).match()
            }
        }
    }
}
