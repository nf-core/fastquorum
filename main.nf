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
include { logResolvedSettings } from './subworkflows/local/utils_nfcore_fastquorum_pipeline'
include { resolveSettings } from './subworkflows/local/utils_nfcore_fastquorum_pipeline'
include { validateSettings } from './subworkflows/local/utils_nfcore_fastquorum_pipeline'
include { PREPARE_GENOME } from './subworkflows/local/prepare_genome'

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    PARAMETER TYPES
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/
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
    groupreadsbyumi_strategy: String?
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
    bwamem3: String?
    bwa: String? // removed, see validateInputParameters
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

    def settings = resolveSettings(params)
    validateSettings(settings)
    logResolvedSettings(settings)

    //
    // WORKFLOW: Run main workflow
    //
    NFCORE_FASTQUORUM(
        settings,
        PIPELINE_INITIALISATION.out.samplesheet
    )
    //
    // SUBWORKFLOW: Run completion tasks
    //
    PIPELINE_COMPLETION(
        settings,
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
    settings // map: parameters returned by resolveSettings
    samplesheet // channel: samplesheet read in from --input

    main:
    def fasta = settings.fasta
    def fasta_fai = settings.fasta_fai
    def dict = settings.dict
    def bwamem3 = settings.bwamem3

    // Initialize fasta file with meta map:
    def ch_fasta = channel.fromPath(fasta).map { it -> [[id: it.baseName], it] }.collect()

    // WORKFLOW: build indexes if needed
    PREPARE_GENOME(ch_fasta, bwamem3, dict, fasta_fai)

    // Gather built indices or get them from the params
    // Built from the fasta file:
    def ch_dict = dict
        ? channel.fromPath(dict).map { it -> [[id: 'dict'], it] }.collect()
        : PREPARE_GENOME.out.dict
    def ch_fasta_fai = fasta_fai
        ? channel.fromPath(fasta_fai).map { it -> [[id: 'fai'], it] }.collect()
        : PREPARE_GENOME.out.fasta_fai
    def ch_bwamem3 = bwamem3
        ? channel.fromPath(bwamem3).map { it -> [[id: 'bwamem3'], it] }.collect()
        : PREPARE_GENOME.out.bwamem3
    //
    // WORKFLOW: Run pipeline
    //
    FASTQUORUM(
        settings,
        samplesheet,
        ch_bwamem3,
        ch_dict,
        PREPARE_GENOME.out.fasta,
        ch_fasta_fai,
    )

    emit:
    multiqc_report = FASTQUORUM.out.multiqc_report // channel: /path/to/multiqc_report.html
}
