#!/usr/bin/env nextflow
/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    nf-core/fastquorum
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    Github : https://github.com/nf-core/fastquorum
    Website: https://nf-co.re/fastquorum
    Slack  : https://nfcore.slack.com/channels/fastquorum
----------------------------------------------------------------------------------------
*/

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    IMPORT FUNCTIONS / MODULES / SUBWORKFLOWS / WORKFLOWS
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

include { FASTQUORUM } from './workflows/fastquorum'
include { PIPELINE_INITIALISATION } from './subworkflows/local/utils_nfcore_fastquorum_pipeline'
include { PIPELINE_COMPLETION } from './subworkflows/local/utils_nfcore_fastquorum_pipeline'
include { PREPARE_GENOME } from './subworkflows/local/prepare_genome'

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    GENOME PARAMETER VALUES
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/
include { getGenomeAttribute } from './subworkflows/local/utils_nfcore_fastquorum_pipeline'
include { validate_effective_params } from './subworkflows/local/utils_nfcore_fastquorum_pipeline'

params {
    // Defaults are in nextflow.config. Types convert command-line values, which are otherwise strings.
    // call_min_reads, filter_min_reads, filter_max_base_error_rate and help accept several types, so they are not declared.

    // Input/output options
    input: String?
    outdir: String?
    email: String?
    multiqc_title: String?

    // Main options
    mode: String
    duplex_seq: Boolean

    // Consensus options
    groupreadsbyumi_strategy: String
    groupreadsbyumi_edits: Integer
    correct_umis_max_mismatches: Integer
    correct_umis_min_distance: Integer
    call_min_baseq: Integer
    filter_min_baseq: Integer

    // Reference genome options
    genome: String?
    fasta: String?
    fasta_fai: String?
    dict: String?
    bwa: String?
    igenomes_ignore: Boolean
    igenomes_base: String
    save_reference: Boolean

    // Institutional config options
    custom_config_version: String
    custom_config_base: String
    config_profile_name: String?
    config_profile_description: String?
    config_profile_contact: String?
    config_profile_url: String?

    // Generic options
    version: Boolean
    publish_dir_mode: String
    email_on_fail: String?
    plaintext_email: Boolean
    max_multiqc_email_size: String
    monochrome_logs: Boolean
    multiqc_config: String?
    multiqc_logo: String?
    multiqc_methods_description: String?
    multiqc_replace_names: String?
    multiqc_sample_names: String?
    validate_params: Boolean
    pipelines_testdata_base_path: String
    trace_report_suffix: String
    help_full: Boolean
    show_hidden: Boolean
}

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    RUN MAIN WORKFLOW
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

//
// WORKFLOW: Run main analysis pipeline depending on type of input
//
workflow {
    //
    // SUBWORKFLOW: Run initialisation tasks
    //
    PIPELINE_INITIALISATION(
        params.version,
        params.validate_params,
        params.monochrome_logs,
        args,
        params.outdir,
        params.input,
        params.help,
        params.help_full,
        params.show_hidden,
    )

    // Resolve once without mutating typed params; computation and reports use these values.
    def effective_params = params + [
        fasta: resolveReference('fasta'),
        fasta_fai: resolveReference('fasta_fai'),
        dict: resolveReference('dict'),
        bwa: resolveReference('bwa'),
        groupreadsbyumi_strategy: params.groupreadsbyumi_strategy ?: (params.duplex_seq ? 'Paired' : 'Adjacency'),
        call_min_reads: params.call_min_reads == '' ? (params.duplex_seq ? '1 1 0' : '1') : params.call_min_reads,
        filter_min_reads: params.duplex_seq
            ? (params.filter_min_reads ?: '3 1 1')
            : (params.filter_min_reads == '' ? '3' : params.filter_min_reads),
    ]
    if (params.validate_params) {
        // Apply the configured nf-schema policy to late-resolved reference values too.
        validate_effective_params(effective_params.findAll { _key, value -> value != null })
    }

    //
    // WORKFLOW: Run main workflow
    //
    NFCORE_FASTQUORUM(
        effective_params,
        PIPELINE_INITIALISATION.out.samplesheet
    )
    //
    // SUBWORKFLOW: Run completion tasks
    //
    PIPELINE_COMPLETION(
        effective_params,
        params.email,
        params.email_on_fail,
        params.plaintext_email,
        params.outdir,
        params.monochrome_logs,
        NFCORE_FASTQUORUM.out.multiqc_report,
    )
}

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    NAMED WORKFLOWS FOR PIPELINE
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

workflow NFCORE_FASTQUORUM {
    take:
    params // map: effective reference and consensus parameters
    samplesheet // channel: samplesheet read in from --input

    main:
    def fasta = params.fasta
    def fasta_fai = params.fasta_fai
    def dict = params.dict
    def bwa = params.bwa

    // Initialize fasta file with meta map:
    def ch_fasta = fasta ? channel.fromPath(fasta).map { it -> [[id: it.baseName], it] }.collect() : channel.empty()

    if (params.duplex_seq && !(params.groupreadsbyumi_strategy in ['', 'Paired'])) {
        log.error("config groupreadsbyumi_strategy must be 'Paired' for duplex-sequencing data")
        exit(1)
    }
    if (!params.duplex_seq && params.groupreadsbyumi_strategy == 'Paired') {
        log.error("config groupreadsbyumi_strategy cannot be 'Paired' for non-duplex-sequencing data")
        exit(1)
    }

    // WORKFLOW: build indexes if needed
    PREPARE_GENOME(ch_fasta, bwa, dict, fasta_fai)

    // Gather built indices or get them from the params
    // Built from the fasta file:
    def ch_dict = dict
        ? channel.fromPath(dict).map { it -> [[id: 'dict'], it] }.collect()
        : PREPARE_GENOME.out.dict
    def ch_fasta_fai = fasta_fai
        ? channel.fromPath(fasta_fai).map { it -> [[id: 'fai'], it] }.collect()
        : PREPARE_GENOME.out.fasta_fai
    def ch_bwa = bwa
        ? channel.fromPath(bwa).map { it -> [[id: 'bwa'], it] }.collect()
        : PREPARE_GENOME.out.bwa
    //
    // WORKFLOW: Run pipeline
    //
    FASTQUORUM(
        params,
        samplesheet,
        ch_bwa,
        ch_dict,
        ch_fasta,
        ch_fasta_fai,
    )

    emit:
    multiqc_report = FASTQUORUM.out.multiqc_report // channel: /path/to/multiqc_report.html
}

// Falls back to --genome when the param is not set
def resolveReference(String name) {
    return params[name] ?: getGenomeAttribute(name)
}
