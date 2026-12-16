//
// Align an unmapped BAM with bwa-mem3, keeping its tags
//

include { BWAMEM3_MEM  } from '../../../modules/nf-core/bwamem3/mem/main'
include { FGUMI_FASTQ  } from '../../../modules/nf-core/fgumi/fastq/main'
include { FGUMI_ZIPPER } from '../../../modules/nf-core/fgumi/zipper/main'

workflow ALIGN_BAM {
    take:
    ch_unmapped_bam // channel: [ val(meta), path(bam) ]
    ch_reference    // channel: [ val(meta), path(fasta), path(fasta_fai), path(dict) ]
    ch_bwamem3      // channel: [ val(meta), path(bwamem3) ]

    main:
    FGUMI_FASTQ(ch_unmapped_bam)

    BWAMEM3_MEM(FGUMI_FASTQ.out.reads, ch_bwamem3, [[], []], false, '')

    FGUMI_ZIPPER(BWAMEM3_MEM.out.aligned.join(ch_unmapped_bam, failOnDuplicate: true, failOnMismatch: true), ch_reference)

    emit:
    bam = FGUMI_ZIPPER.out.bam // channel: [ val(meta), path(bam) ]
}
