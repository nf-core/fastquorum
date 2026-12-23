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

params.fasta = getGenomeAttribute('fasta')
params.fasta_fai = getGenomeAttribute('fasta_fai')
params.dict = getGenomeAttribute('dict')
params.bwamem3 = getGenomeAttribute('bwamem3')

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

    //
    // WORKFLOW: Run main workflow
    //
    NFCORE_FASTQUORUM(
        PIPELINE_INITIALISATION.out.samplesheet
    )
    //
    // SUBWORKFLOW: Run completion tasks
    //
    PIPELINE_COMPLETION(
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
    samplesheet // channel: samplesheet read in from --input

    main:
    // Initialize fasta file with meta map:
    fasta = params.fasta ? channel.fromPath(params.fasta).map { it -> [[id: it.baseName], it] }.collect() : channel.empty()

    // Set various consensus calling and filtering parameters if not given
    if (params.duplex_seq) {
        if (params.groupreadsbyumi_strategy == '') {
            params.replace("groupreadsbyumi_strategy", 'Paired')
        }
        else if (params.groupreadsbyumi_strategy != 'Paired') {
            log.error("config groupreadsbyumi_strategy must be 'Paired' for duplex-sequencing data")
            exit(1)
        }
        if (params.call_min_reads == '') {
            params.replace("call_min_reads", '1 1 0')
        }
        if (!params.filter_min_reads) {
            params.replace("filter_min_reads", '3 1 1')
        }
    }
    else {
        if (params.groupreadsbyumi_strategy == '') {
            params.replace("groupreadsbyumi_strategy", 'Adjacency')
        }
        else if (params.groupreadsbyumi_strategy == 'Paired') {
            log.error("config groupreadsbyumi_strategy cannot be 'Paired' for non-duplex-sequencing data")
            exit(1)
        }
        if (params.call_min_reads == '') {
            params.replace("call_min_reads", '1')
        }
        if (params.filter_min_reads == '') {
            params.replace("filter_min_reads", '3')
        }
    }

    // WORKFLOW: build indexes if needed
    PREPARE_GENOME(fasta, params.bwamem3, params.dict, params.fasta_fai)

    // Gather built indices or get them from the params
    // Built from the fasta file:
    dict = params.dict
        ? channel.fromPath(params.dict).map { it -> [[id: 'dict'], it] }.collect()
        : PREPARE_GENOME.out.dict
    fasta_fai = params.fasta_fai
        ? channel.fromPath(params.fasta_fai).map { it -> [[id: 'fai'], it] }.collect()
        : PREPARE_GENOME.out.fasta_fai
    bwamem3 = params.bwamem3
        ? channel.fromPath(params.bwamem3).map { it -> [[id: 'bwamem3'], it] }.collect()
        : PREPARE_GENOME.out.bwamem3
    //
    // WORKFLOW: Run pipeline
    //
    FASTQUORUM(
        params,
        samplesheet,
        bwamem3,
        dict,
        PREPARE_GENOME.out.fasta,
        fasta_fai,
    )

    emit:
    multiqc_report = FASTQUORUM.out.multiqc_report // channel: /path/to/multiqc_report.html
}
