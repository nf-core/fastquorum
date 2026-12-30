//
// Subworkflow with functionality specific to the nf-core/fastquorum pipeline
//

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    IMPORT FUNCTIONS / MODULES / SUBWORKFLOWS
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

include { UTILS_NFSCHEMA_PLUGIN } from '../../nf-core/utils_nfschema_plugin'
include { paramsSummaryMap } from 'plugin/nf-schema'
include { samplesheetToList } from 'plugin/nf-schema'
include { readStructure } from 'plugin/nf-fgbio'
include { completionEmail } from '../../nf-core/utils_nfcore_pipeline'
include { completionSummary } from '../../nf-core/utils_nfcore_pipeline'
include { UTILS_NFCORE_PIPELINE } from '../../nf-core/utils_nfcore_pipeline'
include { UTILS_NEXTFLOW_PIPELINE } from '../../nf-core/utils_nextflow_pipeline'

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    SUBWORKFLOW TO INITIALISE PIPELINE
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

workflow PIPELINE_INITIALISATION {
    take:
    version // boolean: Display version and exit
    validate_params // boolean: Boolean whether to validate parameters against the schema at runtime
    monochrome_logs // boolean: Do not use coloured log outputs
    nextflow_cli_args //   array: List of positional nextflow CLI args
    outdir //  string: The output directory where the results will be saved
    input //  string: Path to input samplesheet
    help
    help_full
    show_hidden

    main:

    ch_versions = channel.empty()

    //
    // Print version and exit if required and dump pipeline parameters to JSON file
    //
    UTILS_NEXTFLOW_PIPELINE(
        version,
        true,
        outdir,
        workflow.profile.tokenize(',').intersect(['conda', 'mamba']).size() >= 1,
    )

    //
    // Validate parameters and generate parameter summary to stdout
    //
    def before_text = """
-\033[2m----------------------------------------------------\033[0m-
                                        \033[0;32m,--.\033[0;30m/\033[0;32m,-.\033[0m
\033[0;34m        ___     __   __   __   ___     \033[0;32m/,-._.--~\'\033[0m
\033[0;34m  |\\ | |__  __ /  ` /  \\ |__) |__         \033[0;33m}  {\033[0m
\033[0;34m  | \\| |       \\__, \\__/ |  \\ |___     \033[0;32m\\`-._,-`-,\033[0m
                                        \033[0;32m`._,._,\'\033[0m
\033[0;35m  nf-core/fastquorum ${workflow.manifest.version}\033[0m
-\033[2m----------------------------------------------------\033[0m-
"""
    def after_text = """${workflow.manifest.doi ? "\n* The pipeline\n" : ""}${workflow.manifest.doi.tokenize(",").collect { doi -> "    https://doi.org/${doi.trim().replace('https://doi.org/', '')}" }.join("\n")}${workflow.manifest.doi ? "\n" : ""}
* The nf-core framework
    https://doi.org/10.1038/s41587-020-0439-x

* Software dependencies
    https://github.com/nf-core/fastquorum/blob/main/CITATIONS.md
"""
    def command = "nextflow run ${workflow.manifest.name} -profile <docker/singularity/.../institute> --input samplesheet.csv --outdir <OUTDIR>"

    UTILS_NFSCHEMA_PLUGIN(
        workflow,
        validate_params,
        null,
        help,
        help_full,
        show_hidden,
        before_text,
        after_text,
        command,
        null,
    )

    //
    // Check config provided to the pipeline
    //
    UTILS_NFCORE_PIPELINE(
        nextflow_cli_args
    )

    //
    // Custom validation for pipeline parameters
    //
    validateInputParameters()

    //
    // Create channel from input file provided through params.input
    //

    // Parse samplesheet into a plain Groovy list — ordering is deterministic
    def rows = samplesheetToList(params.input, "${projectDir}/assets/schema_input.json")

    // Step 1: Compute meta.id and validate each row
    rows = rows.collect { meta, fastq_1, fastq_2, fastq_3, fastq_4 ->
        meta.id = meta.library_id ? meta.library_id : meta.sample
        return validateInputSamplesheetRow([meta.id, meta, [fastq_1, fastq_2, fastq_3, fastq_4]])
    }

    // Step 2: Cross-group validation (library_id constraints)
    validateLibraryIds(rows)

    // Step 3: Group by meta.id, validate within-group, and flatten to per-run items
    def processed = rows.groupBy { row -> row[0] }
        .collectMany { id, groupRows ->
            def metas = groupRows.collect { r -> r[1] }
            def fastqs = groupRows.collect { r -> r[2] }
            validateInputSamplesheet(id, metas, fastqs)
        }

    // Step 4: Create channel from the fully validated, ordered list
    channel.fromList(processed).set { ch_samplesheet }

    emit:
    samplesheet = ch_samplesheet
    versions = ch_versions
}

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    SUBWORKFLOW FOR PIPELINE COMPLETION
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

workflow PIPELINE_COMPLETION {
    take:
    settings // map: parameters returned by resolveSettings
    email // string: email address
    email_on_fail // string: email address sent on pipeline failure
    plaintext_email // boolean: Send plain-text email instead of HTML
    outdir // path: Path to output directory where results will be published
    monochrome_logs // boolean: Disable ANSI colour codes in log output
    multiqc_report // string: Path to MultiQC report

    main:
    summary_params = settingsSummary(settings)
    def multiqc_reports = multiqc_report.toList()

    //
    // Completion email and summary
    //
    workflow.onComplete {
        if (email || email_on_fail) {
            completionEmail(
                summary_params,
                email,
                email_on_fail,
                plaintext_email,
                outdir,
                monochrome_logs,
                multiqc_reports.isBound() ? multiqc_reports.getVal() : [],
            )
        }

        completionSummary(monochrome_logs)
    }

    workflow.onError {
        log.error "Pipeline failed. Please refer to troubleshooting docs for common issues: https://nf-co.re/docs/running/troubleshooting"
    }
}

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    FUNCTIONS
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

//
// Names of the parameters that hold a reference, each of which can come from the entry of `--genome`
//
def referenceNames() {
    return ['fasta', 'fasta_fai', 'dict', 'bwamem3']
}

//
// Resolve the parameters whose value depends on others, and return all parameters with those values filled in:
// 1. The references come from the entry of `--genome` when not given.
// 2. The grouping strategy and read thresholds default to values that depend on `--duplex_seq`.
// The thresholds are strings, as they hold one to three values.
//
def resolveSettings(input_params) {
    def genome_files = input_params.genomes?.get(input_params.genome) ?: [:]
    def references = referenceNames().collectEntries { name -> [name, input_params[name] ?: genome_files[name]] }
    def defaults = input_params.duplex_seq
        ? [groupreadsbyumi_strategy: 'Paired', call_min_reads: '1 1 0', filter_min_reads: '3 1 1']
        : [groupreadsbyumi_strategy: 'Adjacency', call_min_reads: '1', filter_min_reads: '3']
    def consensus = defaults.collectEntries { name, default_value ->
        // NB: zero is a valid threshold, so convert to a string before testing for truth
        [name, input_params[name]?.toString()?.tokenize()?.join(' ') ?: default_value]
    }
    // fgbio accepts strategy names in any case
    consensus.groupreadsbyumi_strategy = consensus.groupreadsbyumi_strategy.toLowerCase().capitalize()
    def error_rate = [filter_max_base_error_rate: input_params.filter_max_base_error_rate?.toString()?.tokenize()?.join(' ')]
    return input_params + references + consensus + error_rate
}

//
// Names of the read thresholds that the run uses: high-throughput mode filters with call_min_reads
//
def readThresholdNames(settings) {
    return settings.mode == 'rd' ? ['call_min_reads', 'filter_min_reads'] : ['call_min_reads']
}

//
// Where a reference was given, for error messages
//
def referenceSource(settings, name) {
    def from_genome = settings.genomes?.get(settings.genome)?.get(name) == settings[name]
    return from_genome ? "params.genomes.${settings.genome}.${name}; fix that entry or give --${name}" : "--${name}"
}

//
// Stop the run if a tool would reject the resolved settings, as it would do so only after hours of work. nf-schema checks
// each parameter as given, but not the references of `--genome` or rules that involve several values.
//
def validateSettings(settings) {
    if (!settings.fasta) {
        def source = settings.genome ? "params.genomes has none for --genome ${settings.genome}; give --fasta" : 'give --fasta, or a --genome that has one'
        error("No reference FASTA: ${source}")
    }
    referenceNames().each { name ->
        // NB: file() returns a list for a path with wildcards
        def files = settings[name] ? [file(settings[name])].flatten() : []
        if (settings[name] && (!files || !files.every { path -> path.exists() })) {
            error("Reference does not exist: ${settings[name]} (from ${referenceSource(settings, name)})")
        }
    }

    // ALIGN_BAM also checks this, but only after the first tasks. Like ALIGN_BAM, accept an index in a subdirectory
    def suffix = '.bwt.2bit.64'
    if (settings.bwamem3 && ![file(settings.bwamem3)].flatten().any { path ->
        path.isDirectory() && files("${path.toUriString().replaceAll('/+$', '')}/**${suffix}")
    }) {
        error("No BWA-MEM3 index (*${suffix}) in ${settings.bwamem3} (from ${referenceSource(settings, 'bwamem3')}). An index built with `bwa index` does not work, use `bwa-mem3 index`. If no index is given, the pipeline builds one.")
    }

    if (!settings.bwamem3 && settings.genomes?.get(settings.genome)?.get('bwa')) {
        log.warn("--genome ${settings.genome} has a bwa index, which bwa-mem3 cannot read, so a BWA-MEM3 index will be built. Give --bwamem3 to use an existing one.")
    }

    def strategy = settings.groupreadsbyumi_strategy
    def strategies = ['Identity', 'Edit', 'Adjacency', 'Paired']
    if (!strategies.contains(strategy)) {
        error("--groupreadsbyumi_strategy '${strategy}' must be one of: ${strategies.join(', ')}")
    }
    if ((strategy == 'Paired') != settings.duplex_seq) {
        error("--groupreadsbyumi_strategy '${strategy}' requires --duplex_seq ${!settings.duplex_seq}: use 'Paired' for duplex-sequencing data only")
    }
    if (strategy == 'Identity' && settings.groupreadsbyumi_edits != 0) {
        error("--groupreadsbyumi_strategy 'Identity' requires --groupreadsbyumi_edits 0")
    }

    readThresholdNames(settings).each { name ->
        def values = settings[name].tokenize()
        if (!values.every { value -> value.isInteger() }) {
            error("--${name} '${settings[name]}' must be one to three space-separated whole numbers")
        }
        def numbers = values.collect { value -> value.toInteger() }
        if (numbers != numbers.sort(false).reverse()) {
            error("--${name} '${settings[name]}' must be ordered from high to low")
        }
    }
    if (!settings.duplex_seq && !(settings.call_min_reads ==~ /0*[1-9][0-9]*/)) {
        error("--call_min_reads '${settings.call_min_reads}' must be a single value of at least 1 when --duplex_seq is false")
    }

    def error_rates = settings.filter_max_base_error_rate.toString().tokenize()
    if (!(error_rates.size() in 1..3) || !error_rates.every { rate -> rate.isBigDecimal() && rate.toBigDecimal() >= 0 && rate.toBigDecimal() <= 1 }) {
        error("--filter_max_base_error_rate '${settings.filter_max_base_error_rate}' must be one to three space-separated numbers from 0 to 1")
    }
    // The second and third values are for the two single-strand consensuses, the third for the one with the higher rate
    if (error_rates.size() == 3 && error_rates[1].toBigDecimal() > error_rates[2].toBigDecimal()) {
        error("--filter_max_base_error_rate '${settings.filter_max_base_error_rate}' must have a third value at least as high as the second")
    }
}

//
// Stop on references that the tools would process silently but incorrectly. This needs the indices, which the run may build
//
def checkReference(dict, fasta_fai, mode) {
    def sequences = dict.readLines().findAll { line -> line.startsWith('@SQ') }.collect { line ->
        line.tokenize('\t').findAll { field -> field.contains(':') }.collectEntries { field -> field.split(':', 2) as List }
    }

    // fgumi 0.9.0 keeps 16 bits of the reference index in its template-coordinate sort key, and the last value marks an
    // unmapped mate. Past 65,535 sequences, reads are misordered and GroupReadsByUmi can split UMI families.
    // Remove when ALIGN_BAM and FGUMI_MERGE use a release with https://github.com/fulcrumgenomics/fgumi/pull/1220.
    def max_sequences = 65535
    if (sequences.size() > max_sequences) {
        error("${dict.name} has ${sequences.size()} sequences: at most ${max_sequences} are supported. Use a reference with fewer sequences.")
    }

    // A BAM index cannot hold reads past 2^29 bases: fgumi 0.9.0 leaves them out silently, samtools stops
    def max_length = 536870912
    def too_long = sequences.find { sequence -> (sequence.LN ?: 0).toLong() > max_length }
    if (too_long && mode == 'ht') {
        error("${dict.name} has a sequence longer than ${max_length} bases (${too_long.SN}), which is not supported: a BAM index cannot hold the reads past that position.")
    }
    if (too_long) {
        log.warn("${dict.name} has a sequence longer than ${max_length} bases (${too_long.SN}). FilterConsensusReads will fail if a consensus read maps past that position, as a BAM index cannot hold it.")
    }

    // fgbio FilterConsensusReads takes the reference bases by position in the FASTA, and would write wrong NM, MD and UQ tags.
    // The offsets give the order in the FASTA, whatever the order of the lines. Stub runs make empty indices
    def fasta_names = fasta_fai.readLines().collect { line -> line.tokenize('\t') }.sort { fields -> fields[2].toLong() }.collect { fields -> fields[0] }
    def dict_names = sequences.collect { sequence -> sequence.SN }
    if (fasta_names && dict_names && fasta_names != dict_names) {
        error("${dict.name} and ${fasta_fai.name} do not have the same sequences in the same order. Give a --dict made from the FASTA, or omit it to make one.")
    }
}

//
// The settings that resolveSettings filled in and that the run uses, for reporting, with the two that the defaults and the
// steps depend on: the parameter summary leaves those out when they have their default value
//
def resolvedSettings(settings) {
    def names = ['mode', 'duplex_seq'] + referenceNames() + ['groupreadsbyumi_strategy'] + readThresholdNames(settings)
    return names.findAll { name -> settings[name] != null }.collectEntries { name -> [name, settings[name].toString()] }
}

//
// Log the resolved settings, as the parameter summary at launch shows only those given by the user
//
def logResolvedSettings(settings) {
    def lines = resolvedSettings(settings).collect { name, value -> "  ${name.padRight(26)}: ${value}" }
    log.info((['Resolved settings'] + lines).join('\n'))
}

//
// Summarise the parameters given by the user, plus the resolved settings
//
def settingsSummary(settings) {
    return paramsSummaryMap(workflow, parameters_schema: 'nextflow_schema.json') + ['Resolved settings': resolvedSettings(settings)]
}

//
// Check and validate pipeline parameters
//
def validateInputParameters() {
    genomeExistsError()
    // `--bwa` (a bwa index) was replaced by `--bwamem3`: fail rather than silently building a new index
    if (params.bwa != null) {
        error("The `--bwa` parameter was removed: the pipeline now aligns with bwa-mem3. Use `--bwamem3` with the directory of a BWA-MEM3 index (or a `bwa-mem2 index` 2.1+ index), or omit it to build one.")
    }
}

// Validates channels from input samplesheet _before_ grouping by the sample identifier
//
// Assumes that multiples runs (e.g. lanes) for a given sample have not been grouped together.  Row should be a tuple:
// 1. The unique sample identifier
// 2. The metadata for the sample
// 3. The list of FASTQs to use for the sample
//
// Validates:
// 1. The number of FASTQs matches the number of segments in the read structure.  E.g. for paired end reads, there must
//    be two FASTQs (R1 and R2), and two segments in the read structure (e.g. "12M+T" and "+T").  NB: a read structure
//    is a space delimited string where each value is a _read segment_.  See:
//    https://github.com/fulcrumgenomics/fgbio/wiki/Read-Structures
def validateInputSamplesheetRow(row) {
    def (meta, fastqs) = row[1..2]
    def num_segments = meta.read_structure.tokenize(" ").size()
    def num_fastqs = fastqs.flatten().size()
    if (num_segments < num_fastqs) {
        error("Please check input samplesheet -> Too few read structures (${num_segments}) for ${num_fastqs} FASTQs for ${meta.id}")
    }
    else if (num_segments > num_fastqs) {
        error("Please check input samplesheet -> Too many read structures (${num_segments}) for ${num_fastqs} FASTQs for ${meta.id}")
    }

    // Validate the read structure
    meta.read_structure.tokenize(" ").each { rs->
        // If parsing the read structure fails, then a java.lang.reflect.InvocationTargetException will be thrown, with
        // the cause containing the exception produced by fgbio.
        try {
            readStructure(rs)
        } catch (java.lang.reflect.InvocationTargetException ex) {
            def message = """
                |Please check input samplesheet -> Read structure`${rs}` invalid
                |
                |   ${ex.getCause().getMessage()}
                |
                |   For more information on read structures, visit: https://github.com/fulcrumgenomics/fgbio/wiki/Read-Structures
                |
                |   Validate your read structures here: https://fulcrumgenomics.github.io/fgbio/validate-read-structure.html
                |""".stripMargin()
            error(message)
            throw ex
        }
    }

    // NB: the collect here doesn't care which FASTQ list is empty
    return [row[0], row[1], row[2].findAll { fq -> fq.size() > 0 }]
}

//
// Validate library_id constraints across all samples
//
def validateLibraryIds(rows) {
    // All-or-nothing: if any row for a sample provides library_id, all must
    rows.groupBy { row -> row[1].sample }.each { sample, sampleRows ->
        def lib_ids = sampleRows.collect { r -> r[1].library_id }
        def provided = lib_ids.findAll { v -> v }
        if (provided.size() > 0 && provided.size() != lib_ids.size()) {
            error("Please check input samplesheet -> if library_id is provided for any row of a sample, it must be provided for all rows: ${sample}")
        }
    }

    // Global uniqueness: library_id must not be reused across different samples
    def lib_to_sample = [:]
    rows.each { row ->
        def lib = row[1].library_id
        if (lib) {
            def sample = row[1].sample
            if (lib_to_sample.containsKey(lib) && lib_to_sample[lib] != sample) {
                error("Please check input samplesheet -> library_id '${lib}' is used for multiple samples: ${lib_to_sample[lib]} and ${sample}")
            }
            lib_to_sample[lib] = sample
        }
    }

    // Processing-unit collision: meta.id (library_id, or sample when no library_id) is the unit that
    // rows are grouped and merged on. Guard against a bare sample name colliding with a different
    // sample's library_id, which would otherwise silently merge reads from unrelated samples.
    def id_to_sample = [:]
    rows.each { row ->
        def id = row[1].id
        def sample = row[1].sample
        if (id_to_sample.containsKey(id) && id_to_sample[id] != sample) {
            error("Please check input samplesheet -> processing unit '${id}' (a sample name and/or library_id) maps to multiple samples: ${id_to_sample[id]} and ${sample}")
        }
        id_to_sample[id] = sample
    }
}

//
// Validate channels from input samplesheet _after_ grouping by the processing unit identifier (meta.id).
//
// Validates:
// 1. The number of FASTQs is the same across all runs.
// 2. The read structure is the same for all runs.
// 3. If provided, the UMI file is the same for all runs of a sample.
// 4. Lane and flowcell follow all-or-nothing rules.
// 5. A sample/library with multiple runs provides lane and/or flowcell to identify each run.
// 6. (flowcell, lane) pairs are unique.
//
// Returns:
// A list of [meta, fastqs] tuples, one per run, carrying any user-provided lane/flowcell.
//
def validateInputSamplesheet(id, metas, fastqs) {
    def fastqs_per_sample_ok = fastqs.collect { fq -> fq.size() }.unique().size == 1
    if (!fastqs_per_sample_ok) {
        error("Please check input samplesheet -> Multiple runs of a library must have the same number of FASTQs: ${id}")
    }
    def read_structures_ok = metas.collect { m -> m.read_structure }.unique().size == 1
    if (!read_structures_ok) {
        error("Please check input samplesheet -> Multiple runs of a library must have the same read structure: ${id}")
    }
    def umi_files_ok = metas.collect { m -> m.umi_file }.unique().size == 1
    if (!umi_files_ok) {
        error("Please check input samplesheet -> Multiple runs of a library must have the same umi_file: ${id}")
    }

    // Collect per-row lane and flowcell values, normalized to strings so the uniqueness check below
    // and the output prefix treat e.g. integer 1 and string "1" as the same value.
    // (nf-schema returns [] for empty CSV cells, which is falsy.)
    def lanes = metas.collect { m -> m.lane ? m.lane.toString() : null }
    def flowcells = metas.collect { m -> m.flowcell ? m.flowcell.toString() : null }

    // All-or-nothing for lane
    def provided_lanes = lanes.findAll { v -> v }
    if (provided_lanes.size() > 0 && provided_lanes.size() != lanes.size()) {
        error("Please check input samplesheet -> if lane is provided for any run, it must be provided for all runs: ${id}")
    }

    // All-or-nothing for flowcell
    def provided_flowcells = flowcells.findAll { v -> v }
    if (provided_flowcells.size() > 0 && provided_flowcells.size() != flowcells.size()) {
        error("Please check input samplesheet -> if flowcell is provided for any run, it must be provided for all runs: ${id}")
    }

    // A sample/library with multiple runs must be disambiguated by an explicit lane and/or flowcell.
    // If the rows are distinct libraries, a unique library_id will instead split them into separate units.
    if (metas.size() > 1 && provided_lanes.size() == 0 && provided_flowcells.size() == 0) {
        error("Please check input samplesheet -> a sample/library with multiple runs must provide lane and/or flowcell (or a distinct library_id) to identify each run: ${id}")
    }

    // Validate uniqueness of (flowcell, lane) pairs
    def fc_lane_pairs = [flowcells, lanes].transpose()
    if (fc_lane_pairs.size() != fc_lane_pairs.unique(false).size()) {
        error("Please check input samplesheet -> (flowcell, lane) pairs must be unique within a library: ${id}")
    }

    // Build shared meta from first row + n_merge_pre_consensus count, stripping per-run fields.
    // NB: all per-row fields (read_structure, umi_file, etc.) are validated identical above,
    // so taking metas[0] is safe. If a new per-row field is added, add a uniqueness check above.
    def shared_meta = metas[0].findAll { k, _v -> !(k in ['lane', 'flowcell']) } + [n_merge_pre_consensus: metas.size()]

    // Expand back to per-run items, preserving any user-provided lane/flowcell (already normalized to strings)
    return fastqs.withIndex().collect { fq, index ->
        def run_meta = shared_meta + [lane: lanes[index], flowcell: flowcells[index]]
        return [run_meta, fq]
    }
}

//
// Exit pipeline if incorrect --genome key provided
//
def genomeExistsError() {
    if (params.genomes && params.genome && !params.genomes.containsKey(params.genome)) {
        def error_string = "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~\n" + "  Genome '${params.genome}' not found in any config files provided to the pipeline.\n" + "  Currently, the available genome keys are:\n" + "  ${params.genomes.keySet().join(", ")}\n" + "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~"
        error(error_string)
    }
}
//
// Generate methods description for MultiQC
//
def toolCitationText() {
    // Can use ternary operators to dynamically construct based conditions, e.g. params["run_xyz"] ? "Tool (Foo et al. 2023)" : "",
    // Uncomment function in methodsDescriptionText to render in MultiQC report
    def citation_text = [
        "Tools used in the workflow included:",
        "BWA-MEM3 (https://github.com/fg-labs/bwa-mem3), based on BWA-MEM (Li 2013),",
        "FastQC (Andrews 2010),",
        "FGBio (doi: 10.5281/zenodo.10456900),",
        "fgumi (https://github.com/fulcrumgenomics/fgumi),",
        "MultiQC (Ewels et al. 2016),",
        "SAMtools (Li 2009)",
        ".",
    ].join(' ').trim()

    return citation_text
}

def toolBibliographyText() {
    // Can use ternary operators to dynamically construct based conditions, e.g. params["run_xyz"] ? "<li>Author (2023) Pub name, Journal, DOI</li>" : "",
    // Uncomment function in methodsDescriptionText to render in MultiQC report
    def reference_text = [
        "<li>Li H. Aligning sequence reads, clone sequences and assembly contigs with BWA-MEM. arXiv. 2013 May 26. doi: 10.48550/arXiv.1303.3997</li>",
        "<li>BWA-MEM3, URL: https://github.com/fg-labs/bwa-mem3</li>",
        "<li>Andrews S, (2010) FastQC, URL: https://www.bioinformatics.babraham.ac.uk/projects/fastqc/</li>",
        "<li>Homer N, Fennell T, et al. (2024). fulcrumgenomics/fgbio: Release 2.2.1 (2.2.1). Zenodo. https://doi.org/10.5281/zenodo.10456901</li>",
        "<li>fgumi, URL: https://github.com/fulcrumgenomics/fgumi</li>",
        "<li>Ewels, P., Magnusson, M., Lundin, S., & Käller, M. (2016). MultiQC: summarize analysis results for multiple tools and samples in a single report. Bioinformatics , 32(19), 3047–3048. doi: /10.1093/bioinformatics/btw354</li>",
        "<li>Li H, Handsaker B, Wysoker A, Fennell T, Ruan J, Homer N, Marth G, Abecasis G, Durbin R; 1000 Genome Project Data Processing Subgroup. The Sequence Alignment/Map format and SAMtools. Bioinformatics. 2009 Aug 15;25(16):2078-9. doi: 10.1093/bioinformatics/btp352. Epub 2009 Jun 8. PubMed PMID: 19505943; PubMed Central PMCID: PMC2723002.</li>",
    ].join(' ').trim()

    return reference_text
}

def methodsDescriptionText(mqc_methods_yaml) {
    // Convert  to a named map so can be used as with familiar NXF ${workflow} variable syntax in the MultiQC YML file
    def meta = [:]
    meta.workflow = workflow.toMap()
    meta["manifest_map"] = workflow.manifest.toMap()

    // Pipeline DOI
    if (meta.manifest_map.doi) {
        // Using a loop to handle multiple DOIs
        // Removing `https://doi.org/` to handle pipelines using DOIs vs DOI resolvers
        // Removing ` ` since the manifest.doi is a string and not a proper list
        def temp_doi_ref = ""
        def manifest_doi = meta.manifest_map.doi.tokenize(",")
        manifest_doi.each { doi_ref ->
            temp_doi_ref += "(doi: <a href=\'https://doi.org/${doi_ref.replace("https://doi.org/", "").replace(" ", "")}\'>${doi_ref.replace("https://doi.org/", "").replace(" ", "")}</a>), "
        }
        meta["doi_text"] = temp_doi_ref.substring(0, temp_doi_ref.length() - 2)
    }
    else {
        meta["doi_text"] = ""
    }
    meta["nodoi_text"] = meta.manifest_map.doi ? "" : "<li>If available, make sure to update the text to include the Zenodo DOI of version of the pipeline used. </li>"

    // Tool references
    meta["tool_citations"] = toolCitationText().replaceAll(", \\.", ".").replaceAll("\\. \\.", ".").replaceAll(", \\.", ".")
    meta["tool_bibliography"] = toolBibliographyText()

    def methods_text = mqc_methods_yaml.text

    def engine = new groovy.text.SimpleTemplateEngine()
    def description_html = engine.createTemplate(methods_text).make(meta)

    return description_html.toString()
}
