//
// PREPARE GENOME
//

// Initialize channels based on params or indices that were just built
// Each index is built only when its path is not given

include { BWA_INDEX as BWAMEM1_INDEX } from '../../../modules/nf-core/bwa/index/main'
include { SAMTOOLS_FAIDX } from '../../../modules/nf-core/samtools/faidx/main'
include { SAMTOOLS_DICT } from '../../../modules/nf-core/samtools/dict/main'

workflow PREPARE_GENOME {
    take:
    fasta     // channel: [mandatory] fasta
    bwa       // path: [optional] given bwa index
    dict      // path: [optional] given dict
    fasta_fai // path: [optional] given fasta index

    main:
    versions = channel.empty()

    BWAMEM1_INDEX(bwa ? channel.empty() : fasta)
    SAMTOOLS_FAIDX((fasta_fai ? channel.empty() : fasta).map { meta, f -> [meta, f, []] }, false)
    SAMTOOLS_DICT(dict ? channel.empty() : fasta)

    emit:
    bwa = BWAMEM1_INDEX.out.index.collect() // path: bwa/*
    dict = SAMTOOLS_DICT.out.dict.collect() // path: genome.fasta.dict
    fasta_fai = SAMTOOLS_FAIDX.out.fai.collect() // path: genome.fasta.fai
    versions // channel: [ versions.yml ]
}
